// StyleMe - Pantalla de modo invitado
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:styleme/app/routes.dart';
import 'package:styleme/config/api_config.dart';
import 'package:styleme/config/constants.dart';
import 'package:styleme/config/theme.dart';
import 'package:styleme/services/api_service.dart';
import 'package:styleme/services/image_service.dart';
import 'package:styleme/services/segmentacion_service.dart';
import 'package:styleme/widgets/custom_button.dart';
import 'package:styleme/widgets/momento_selector.dart';
import 'package:styleme/widgets/outfit_visual_card.dart';

const _maxFotos = 10;

// Tiempo total para recortar fondos en el celular; las fotos que falten se
// envían sin recorte.
const _limiteRecortes = Duration(seconds: 30);

class _FotoInvitado {
  _FotoInvitado(this.archivo);

  final File archivo;
  File? recorte;
  bool recorteIntentado = false;
  // Por qué el backend no pudo usar la foto.
  String? motivo;
}

class GuestScreen extends StatefulWidget {
  const GuestScreen({super.key});

  @override
  State<GuestScreen> createState() => _GuestScreenState();
}

class _GuestScreenState extends State<GuestScreen> {
  final ApiService _api = ApiService();
  final String _deviceId = _generarDeviceId();

  static String _generarDeviceId() {
    final rnd = Random();
    const chars = 'abcdef0123456789';
    return List.generate(32, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  final List<_FotoInvitado> _fotos = [];
  // Las fotos de la última petición, en el orden enviado: el backend
  // identifica cada prenda por su posición aquí.
  List<_FotoInvitado> _enviadas = [];
  String _momentoSeleccionado = AppConstants.momentoDefault;
  bool _procesando = false;
  String _etapa = '';
  // Avance de 0 a 1; null mientras el servidor analiza.
  double? _avance;
  String? _error;
  Map<String, dynamic>? _resultado;
  CancelToken? _peticion;

  @override
  void dispose() {
    _peticion?.cancel();
    super.dispose();
  }

  void _snack(String mensaje) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(mensaje),
        backgroundColor: StyleMeTheme.error,
      ));
  }

  // ── Elegir, cambiar y quitar fotos ──────────────────────────
  Future<ResultadoFotos> _elegir(int max) async {
    final resultado =
        await ImageService.preguntarYElegir(context, OpcionesFoto.prenda, max: max);
    if (mounted && resultado.error != null) _snack(resultado.error!);
    return resultado;
  }

  Future<void> _agregarFotos() async {
    final cupo = _maxFotos - _fotos.length;
    if (_procesando || cupo <= 0) return;
    final resultado = await _elegir(cupo);
    if (!mounted || resultado.archivos.isEmpty) return;
    setState(() {
      _fotos.addAll(resultado.archivos.map(_FotoInvitado.new));
      _error = null;
    });
    if (resultado.recortadas) _snack('Puedes subir máximo $_maxFotos fotos');
  }

  Future<void> _cambiarFoto(_FotoInvitado foto) async {
    if (_procesando) return;
    final resultado = await _elegir(1);
    if (!mounted || resultado.archivos.isEmpty) return;
    final i = _fotos.indexOf(foto);
    if (i == -1) return;
    setState(() => _fotos[i] = _FotoInvitado(resultado.archivos.first));
  }

  void _quitarFoto(_FotoInvitado foto) {
    if (_procesando) return;
    setState(() => _fotos.remove(foto));
  }

  // ── Procesar ────────────────────────────────────────────────
  void _avanzar(String etapa, double? avance) {
    if (!mounted) return;
    setState(() {
      _etapa = etapa;
      _avance = avance;
    });
  }

  Future<void> _probar() async {
    if (_procesando || _fotos.isEmpty) return;
    final fotos = List.of(_fotos);
    final peticion = _peticion = CancelToken();
    setState(() {
      _procesando = true;
      _error = null;
      _etapa = 'Preparando tus fotos…';
      _avance = 0;
      for (final f in fotos) {
        f.motivo = null;
      }
    });

    try {
      await _recortarFondos(fotos);
      if (!mounted) return;

      final conRecorte = [
        for (var i = 0; i < fotos.length; i++)
          if (fotos[i].recorte != null) i,
      ];
      final formData = FormData.fromMap({
        'imagenes': [
          for (final f in fotos)
            await MultipartFile.fromFile(
              f.archivo.path,
              filename: f.archivo.path.split('/').last,
            ),
        ],
        'recortes': [
          for (final i in conRecorte)
            await MultipartFile.fromFile(
              fotos[i].recorte!.path,
              filename: 'recorte_$i.png',
              contentType: DioMediaType('image', 'png'),
            ),
        ],
        'indices_recortes': conRecorte,
        'device_id': _deviceId,
        'momento': _momentoSeleccionado,
      });
      if (!mounted) return;

      _avanzar('Subiendo tus fotos…', 0);
      final response = await _api.postFormData(
        ApiConfig.invitadoProbar,
        formData,
        sendTimeout: const Duration(milliseconds: ApiConfig.invitadoTimeout),
        receiveTimeout: const Duration(milliseconds: ApiConfig.invitadoTimeout),
        cancelToken: peticion,
        onSendProgress: (enviado, total) => enviado < total
            ? _avanzar('Subiendo tus fotos…', enviado / total)
            : _avanzar('Analizando tus prendas…', null),
      );
      if (!mounted) return;
      _aplicarRespuesta(response.data as Map<String, dynamic>, fotos);
    } catch (e) {
      dev.log('Prueba gratuita: ${e.runtimeType}', name: '[Invitado]');
      if (!mounted) return;
      setState(() => _error = _mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  // Mismo recorte de fondo que "Agregar prenda". Si una foto falla o se acaba
  // el tiempo, se envía solo la original.
  Future<void> _recortarFondos(List<_FotoInvitado> fotos) async {
    final reloj = Stopwatch()..start();
    for (var i = 0; i < fotos.length; i++) {
      _avanzar('Preparando foto ${i + 1} de ${fotos.length}…', i / fotos.length);
      final foto = fotos[i];
      if (foto.recorteIntentado) continue;
      if (reloj.elapsed > _limiteRecortes) return;
      foto.recorte = await SegmentacionService.recortarFondo(foto.archivo);
      foto.recorteIntentado = true;
      if (!mounted) return;
    }
  }

  void _aplicarRespuesta(Map<String, dynamic> data, List<_FotoInvitado> fotos) {
    setState(() {
      _enviadas = fotos;
      for (final fallo in data['fotos_fallidas'] as List? ?? []) {
        final i = fallo['indice'] as int;
        if (i < fotos.length) fotos[i].motivo = fallo['motivo'] as String?;
      }
      if (data['success'] == true) {
        _resultado = data;
      } else {
        _error = data['mensaje'] as String? ?? 'No pudimos armar un outfit con estas fotos.';
      }
    });
  }

  String _mensajeDeError(Object e) {
    if (e is! DioException) return 'No pudimos leer las fotos. Intenta de nuevo.';
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'El servidor tardó demasiado en responder. Tus fotos siguen aquí.';
      case DioExceptionType.badResponse:
        final codigo = e.response!.statusCode!;
        if (codigo == 429) return 'Ya usaste el modo invitado hoy. ¡Crea una cuenta!';
        final data = e.response!.data;
        final detalle = data is Map ? data['detail'] : null;
        if (codigo < 500 && detalle is String) return detalle;
        return 'El servidor tuvo un problema. Intenta de nuevo.';
      default:
        return 'No hay conexión con el servidor. Revisa tu red; tus fotos siguen aquí.';
    }
  }

  // La foto de una prenda de la respuesta, por su índice.
  String _rutaDe(Map<String, dynamic> prenda) {
    final i = prenda['indice'] as int?;
    if (i == null || i >= _enviadas.length) return '';
    final foto = _enviadas[i];
    return (foto.recorte ?? foto.archivo).path;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StyleMeTheme.background,
      appBar: AppBar(
        title: const Text('Probar StyleMe'),
        backgroundColor: StyleMeTheme.background,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: _resultado == null ? _buildForm() : _buildResultado(),
      ),
    );
  }

  Widget _buildForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: StyleMeTheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: StyleMeTheme.primary.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              const Icon(Icons.info_outline, color: StyleMeTheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '1 prueba gratis por día • Máx 10 prendas\nSin necesidad de registrarte',
                  style: GoogleFonts.poppins(
                    color: StyleMeTheme.textPrimary,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          'Sube fotos de tus prendas',
          style: GoogleFonts.poppins(
            color: StyleMeTheme.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _fotos.isEmpty ? _buildVacio() : _buildCuadricula(),
        const SizedBox(height: 24),
        Text(
          'Clima',
          style: GoogleFonts.poppins(
            color: StyleMeTheme.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 8),
        IgnorePointer(
          ignoring: _procesando,
          child: MomentoSelector(
            valor: _momentoSeleccionado,
            onChanged: (m) => setState(() => _momentoSeleccionado = m),
          ),
        ),
        const SizedBox(height: 28),
        if (_error != null) _buildError(_error!),
        if (_procesando) _buildProgreso(),
        CustomButton(
          texto: _error == null ? 'Generar mi outfit' : 'Reintentar',
          onPressed: _procesando || _fotos.isEmpty ? null : _probar,
          icono: _error == null ? Icons.auto_awesome : Icons.refresh,
        ),
      ],
    );
  }

  Widget _buildVacio() {
    return GestureDetector(
      onTap: _agregarFotos,
      child: Container(
        height: 120,
        width: double.infinity,
        decoration: BoxDecoration(
          color: StyleMeTheme.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: StyleMeTheme.primary.withValues(alpha: 0.3), width: 1.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.add_photo_alternate, color: StyleMeTheme.primary, size: 36),
            const SizedBox(height: 8),
            Text(
              'Toca para agregar al menos 2 prendas',
              style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCuadricula() {
    final puedeAgregar = !_procesando && _fotos.length < _maxFotos;
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 3,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final foto in _fotos) _buildMiniatura(foto),
        if (puedeAgregar)
          GestureDetector(
            onTap: _agregarFotos,
            child: Container(
              decoration: BoxDecoration(
                color: StyleMeTheme.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: StyleMeTheme.primary.withValues(alpha: 0.3)),
              ),
              child: const Icon(Icons.add_photo_alternate,
                  color: StyleMeTheme.primary, size: 30),
            ),
          ),
      ],
    );
  }

  // Tocar la foto la cambia; la X la quita.
  Widget _buildMiniatura(_FotoInvitado foto) {
    final motivo = foto.motivo;
    return GestureDetector(
      onTap: () => _cambiarFoto(foto),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              foto.archivo,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                color: StyleMeTheme.card,
                child: const Icon(Icons.broken_image, color: StyleMeTheme.textSecondary),
              ),
            ),
            if (motivo != null)
              Container(
                padding: const EdgeInsets.fromLTRB(6, 26, 6, 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: StyleMeTheme.error, width: 2),
                ),
                alignment: Alignment.center,
                child: Text(
                  motivo,
                  textAlign: TextAlign.center,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(color: Colors.white, fontSize: 9),
                ),
              ),
            if (!_procesando)
              Positioned(
                top: 4,
                right: 4,
                child: GestureDetector(
                  onTap: () => _quitarFoto(foto),
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(
                      color: Color(0xB3000000),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.close, color: Colors.white, size: 14),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(String mensaje) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StyleMeTheme.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: StyleMeTheme.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: StyleMeTheme.error, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              mensaje,
              style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgreso() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          Text(
            _etapa,
            style: GoogleFonts.poppins(
              color: StyleMeTheme.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: _avance,
            backgroundColor: Colors.white.withValues(alpha: 0.1),
            valueColor: const AlwaysStoppedAnimation<Color>(StyleMeTheme.primary),
            borderRadius: BorderRadius.circular(4),
            minHeight: 4,
          ),
        ],
      ),
    );
  }

  Widget _buildResultado() {
    final prendas = (_resultado!['prendas_detectadas'] as List? ?? []).cast<Map<String, dynamic>>();
    final outfitPrueba = _resultado!['outfit_prueba'] as Map<String, dynamic>?;

    // Construir maps para OutfitVisualCard con archivos locales como imágenes
    Map<String, dynamic> prendaBase = {};
    List<Map<String, dynamic>> complementos = [];

    if (outfitPrueba != null) {
      final baseData = outfitPrueba['prenda_base'] as Map<String, dynamic>? ?? {};
      prendaBase = {
        'tipo': baseData['tipo'] ?? '',
        'color': baseData['color'] ?? '',
        'imagen_url': _rutaDe(baseData),
      };

      final compsRaw = outfitPrueba['complementos'] as List? ?? [];
      for (final c in compsRaw) {
        final cMap = c as Map<String, dynamic>;
        complementos.add({
          'tipo': cMap['tipo'] ?? '',
          'color': cMap['color'] ?? '',
          'score': ((cMap['score'] ?? 0.0) as num).toDouble(),
          'imagen_url': _rutaDe(cMap),
        });
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Título
        Text(
          'Tu outfit StyleMe ✨',
          style: GoogleFonts.poppins(
            color: StyleMeTheme.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Basado en ${prendas.length} prenda${prendas.length != 1 ? 's' : ''} detectada${prendas.length != 1 ? 's' : ''}',
          style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: 16),

        // Grid de imágenes subidas con chips de detección
        if (_enviadas.isNotEmpty) ...[
          Text(
            'Prendas analizadas',
            style: GoogleFonts.poppins(
              color: StyleMeTheme.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 88,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _enviadas.length,
              itemBuilder: (_, i) {
                final p = prendas.where((p) => p['indice'] == i).firstOrNull;
                final motivo = _enviadas[i].motivo;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          _enviadas[i].archivo,
                          width: 80,
                          height: 80,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              Container(width: 80, height: 80, color: StyleMeTheme.card),
                        ),
                      ),
                      if (motivo != null)
                        GestureDetector(
                          onTap: () => _snack(motivo),
                          child: Container(
                            width: 80,
                            height: 80,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: StyleMeTheme.error, width: 2),
                            ),
                            child: const Icon(Icons.warning_amber,
                                color: StyleMeTheme.error, size: 28),
                          ),
                        ),
                      if (p != null)
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: const BorderRadius.vertical(
                                  bottom: Radius.circular(10)),
                            ),
                            child: Text(
                              AppConstants.etiquetaTipo(p['tipo'] as String?),
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontSize: 8,
                                fontWeight: FontWeight.w600,
                              ),
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (_enviadas.any((f) => f.motivo != null)) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < _enviadas.length; i++)
              if (_enviadas[i].motivo != null)
                Text(
                  'Foto ${i + 1}: ${_enviadas[i].motivo}',
                  style: GoogleFonts.poppins(
                      color: StyleMeTheme.textSecondary, fontSize: 12),
                ),
          ],
          const SizedBox(height: 20),
        ],

        // OutfitVisualCard
        if (prendaBase.isNotEmpty)
          OutfitVisualCard(
            prendaBase: prendaBase,
            complementos: complementos,
            titulo: 'Tu outfit de hoy',
          )
        else
          ...prendas.map((p) => _prendaDetectada(p)),

        const SizedBox(height: 20),

        // CTA Banner
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                StyleMeTheme.primary.withValues(alpha: 0.14),
                StyleMeTheme.primaryDark.withValues(alpha: 0.07),
              ],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: StyleMeTheme.primary.withValues(alpha: 0.3)),
          ),
          child: Column(
            children: [
              Text(
                '🎉 ¿Te gustó StyleMe?',
                style: GoogleFonts.poppins(
                  color: StyleMeTheme.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Crea tu cuenta gratis para guardar tus outfits y acceder a todas las funciones',
                style: GoogleFonts.poppins(
                    color: StyleMeTheme.textSecondary, fontSize: 13),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              CustomButton(
                texto: 'Crear cuenta gratis',
                onPressed: () => Navigator.pushNamed(context, AppRoutes.registro),
                icono: Icons.person_add,
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => setState(() {
                  _resultado = null; // las fotos se conservan
                }),
                child: Text(
                  'Seguir explorando',
                  style: GoogleFonts.poppins(
                    color: StyleMeTheme.primary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _prendaDetectada(Map<String, dynamic> p) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: StyleMeTheme.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.checkroom, color: StyleMeTheme.primary, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppConstants.etiquetaTipo(p['tipo'] as String?),
                  style: GoogleFonts.poppins(
                      color: StyleMeTheme.textPrimary,
                      fontWeight: FontWeight.w600),
                ),
                Text(
                  '${p['color']} • ${AppConstants.etiquetaMomento(p['momento'] as String?)}',
                  style: GoogleFonts.poppins(
                      color: StyleMeTheme.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
