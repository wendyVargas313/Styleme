// StyleMe - Controller de Recomendaciones (Provider)
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:styleme/config/api_config.dart';
import 'package:styleme/config/constants.dart';
import 'package:styleme/controllers/mixins/recarga_inteligente.dart';
import 'package:styleme/models/outfit_ia_model.dart';
import 'package:styleme/models/outfit_model.dart';
import 'package:styleme/models/prenda_model.dart';
import 'package:styleme/services/api_service.dart';

enum RecomendacionEstado { inicial, cargando, listo, error }

class RecomendacionController extends ChangeNotifier with RecargaInteligente {
  final ApiService _api = ApiService();

  // Se llama cuando cambia la cantidad de prendas, outfits o guardados.
  final VoidCallback alCambiarTotales;

  RecomendacionController({required this.alCambiarTotales});

  // ── Estado outfits diarios ──────────────────────────────────
  // El mixin RecargaInteligente (haceFaltaRecargar/registrarCarga...) solo
  // se usa para los outfits diarios de esta sección. Los outfits IA de más
  // abajo NUNCA lo tocan — se manejan solo con _generandoIA.
  RecomendacionEstado _estado = RecomendacionEstado.inicial;
  OutfitModel? _outfitActual;
  List<OutfitModel> _outfitsDelDia = [];
  String? _mensajeError;
  bool _ultimoRefrescoFallo = false;

  // ── Estado outfits IA ───────────────────────────────────────
  List<OutfitIAModel> _outfitsIA = [];
  bool _generandoIA = false;
  bool _sinFotoPerfil = false;
  String? _errorIA;
  // 'ok', 'sin_prendas' o 'ia_no_disponible'; null si aún no hay respuesta.
  String? _estadoIA;

  RecomendacionEstado get estado => _estado;
  OutfitModel? get outfitActual => _outfitActual;
  List<OutfitModel> get outfitsDelDia => _outfitsDelDia;
  String? get mensajeError => _mensajeError;
  bool get estaCargando => _estado == RecomendacionEstado.cargando;
  bool get ultimoRefrescoFallo => _ultimoRefrescoFallo;

  // Recarga los outfits diarios solo si hace falta. NUNCA toca los
  // outfits IA (esos se disparan aparte, deliberadamente). Si ya hay una
  // carga en curso (diaria o de generarOutfit, comparten _estado), no
  // dispara otra.
  Future<void> refrescarSiHaceFalta() async {
    if (_estado == RecomendacionEstado.cargando) return;
    if (haceFaltaRecargar) await cargarOutfitsDiarios();
  }

  // Getters IA
  List<OutfitIAModel> get outfitsIA => _outfitsIA;
  bool get generandoIA => _generandoIA;
  bool get sinFotoPerfil => _sinFotoPerfil;
  String? get errorIA => _errorIA;
  bool get iaSinPrendas => _estadoIA == 'sin_prendas';
  bool get iaNoDisponible => _estadoIA == 'ia_no_disponible';

  // Genera outfit basado en una prenda seleccionada. `momento` es opcional:
  // si es null, el backend no filtra candidatos por momento.
  Future<OutfitModel?> generarOutfit({
    required String prendaId,
    String? momento,
    int topK = 3,
  }) async {
    _estado = RecomendacionEstado.cargando;
    _outfitActual = null;
    _mensajeError = null;
    notifyListeners();

    try {
      final body = <String, dynamic>{
        'prenda_id': prendaId,
        'top_k': topK,
      };
      if (momento != null) body['momento'] = momento;

      final response = await _api.post(ApiConfig.recomendarOutfit, data: body);

      final data = response.data as Map<String, dynamic>;

      if (data['success'] == true) {
        alCambiarTotales(); // el backend guarda cada outfit en el historial
        final recomendaciones = data['recomendaciones'] as List? ?? [];

        if (recomendaciones.isEmpty) {
          // El backend no filtra por debajo de un mínimo: si el filtro por
          // momento deja cero candidatos, responde éxito con lista vacía.
          _mensajeError = _mensajeSinCandidatos(momento);
          _estado = RecomendacionEstado.error;
          return null;
        }

        // Construir el OutfitModel desde la respuesta
        _outfitActual = OutfitModel(
          id: data['outfit_id'] ?? '',
          prendaBase: data['prenda_base'] != null
              ? PrendaModel.fromJson(data['prenda_base'])
              : null,
          complementos: recomendaciones
              .map((r) => ComplementoOutfit.fromJson(r as Map<String, dynamic>))
              .toList(),
          momento: momento,
          tipoGeneracion: 'manual',
          generadoEn: data['generado_en'] ?? '',
        );
        _estado = RecomendacionEstado.listo;
        return _outfitActual;
      } else {
        // La respuesta llegó 200 pero sin success == true: antes esto
        // dejaba _estado atascado en "cargando" para siempre.
        _mensajeError = 'No se pudo generar el outfit. Intenta de nuevo.';
        _estado = RecomendacionEstado.error;
        return null;
      }
    } catch (e) {
      _mensajeError = _parsearError(e);
      _estado = RecomendacionEstado.error;
      return null;
    } finally {
      notifyListeners();
    }
  }

  String _mensajeSinCandidatos(String? momento) {
    final normalizado = AppConstants.normalizarMomento(momento);
    if (normalizado == 'soleado') return 'No tienes suficientes prendas para clima soleado';
    if (normalizado == 'lluvioso') return 'No tienes suficientes prendas para clima lluvioso';
    return 'No tienes suficientes prendas compatibles para armar un outfit';
  }

  // Carga los outfits del día. `momento` es opcional: si es null, el
  // backend no filtra por momento.
  Future<void> cargarOutfitsDiarios({String? momento}) async {
    final huboDatosPrevios = _outfitsDelDia.isNotEmpty;
    _estado = RecomendacionEstado.cargando;
    _mensajeError = null;
    notifyListeners();

    try {
      final response = await _api.get(
        ApiConfig.outfitDiario,
        queryParams: momento != null ? {'momento': momento} : {},
      );

      final data = response.data as Map<String, dynamic>;
      final outfitsJson = data['outfits_del_dia'] as List? ?? [];

      // Solo se reemplaza la lista si la respuesta fue exitosa.
      _outfitsDelDia = outfitsJson.map((o) {
        final oMap = o as Map<String, dynamic>;
        return OutfitModel(
          id: oMap['outfit_id'] ?? '',
          prendaBase: oMap['prenda_base'] != null
              ? PrendaModel.fromJson(oMap['prenda_base'])
              : null,
          complementos: (oMap['complementos'] as List? ?? [])
              .map((c) => ComplementoOutfit.fromJson(c as Map<String, dynamic>))
              .toList(),
          momento: data['momento'] as String? ?? momento,
          tipoGeneracion: 'diario',
          generadoEn: data['fecha'] ?? '',
        );
      }).toList();

      _estado = RecomendacionEstado.listo;
      _ultimoRefrescoFallo = false;
      registrarCargaExitosa();
      alCambiarTotales();
    } catch (e) {
      registrarCargaFallida();
      _mensajeError = _parsearError(e);
      if (huboDatosPrevios) {
        _estado = RecomendacionEstado.listo;
        _ultimoRefrescoFallo = true;
      } else {
        _estado = RecomendacionEstado.error;
        _ultimoRefrescoFallo = false;
      }
    }
    notifyListeners();
  }

  // Genera outfits del día con imagen IA via CatVTON. `momento` es
  // opcional: si es null, el backend no filtra por momento.
  Future<void> cargarOutfitsIA({String? momento}) async {
    if (_generandoIA) return; // Evitar llamadas duplicadas
    _generandoIA = true;
    _sinFotoPerfil = false;
    _errorIA = null;
    _estadoIA = null;
    notifyListeners();

    try {
      final response = await _api.post(
        ApiConfig.outfitsIA,
        data: momento != null ? {'momento': momento} : {},
        receiveTimeout: const Duration(milliseconds: ApiConfig.outfitsIATimeout),
      );
      final data = response.data as Map<String, dynamic>;
      _outfitsIA = (data['outfits_ia'] as List? ?? [])
          .map((o) => OutfitIAModel.fromJson(o as Map<String, dynamic>))
          .toList();
      _estadoIA = data['estado'] as String?;
    } catch (e) {
      // El único 400 de este endpoint es la falta de foto de perfil.
      if (e is DioException && e.response?.statusCode == 400) {
        _sinFotoPerfil = true;
      } else {
        _errorIA = 'No se pudieron generar outfits con IA';
      }
    } finally {
      _generandoIA = false;
      notifyListeners();
      // También si falló: el backend guarda los outfits antes de pedir las
      // imágenes.
      alCambiarTotales();
    }
  }

  void limpiarOutfit() {
    _outfitActual = null;
    _estado = RecomendacionEstado.inicial;
    notifyListeners();
  }

  String _parsearError(dynamic e) {
    if (e.toString().contains('400')) {
      return 'Necesitas más prendas en tu guardarropa para generar outfits';
    }
    if (e.toString().contains('404')) return 'Prenda no encontrada';
    return 'Error generando el outfit. Intenta de nuevo.';
  }
}
