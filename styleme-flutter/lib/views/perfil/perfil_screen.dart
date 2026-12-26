// StyleMe - Pantalla de Perfil de Usuario
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:styleme/app/sesion.dart';
import 'package:styleme/config/theme.dart';
import 'package:styleme/controllers/auth_controller.dart';
import 'package:styleme/controllers/totales_controller.dart';
import 'package:styleme/services/image_service.dart';
import 'package:styleme/widgets/glass_kit.dart';

class PerfilScreen extends StatefulWidget {
  final VoidCallback abrirArmario;
  // Recibe el filtro del historial ('all', 'saved'...).
  final ValueChanged<String> abrirHistorial;

  const PerfilScreen({
    super.key,
    required this.abrirArmario,
    required this.abrirHistorial,
  });

  @override
  State<PerfilScreen> createState() => _PerfilScreenState();
}

class _PerfilScreenState extends State<PerfilScreen> {
  bool _subiendoAvatar = false;
  static const _naranja = Color(0xFFFF6B00);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refrescar();
    });
  }

  Future<void> _refrescar() => Future.wait([
        context.read<AuthController>().refrescarPerfil(),
        context.read<TotalesController>().cargar(),
      ]);

  Future<void> _seleccionarAvatar() async {
    final resultado = await ImageService.preguntarYElegir(
      context,
      const OpcionesFoto(calidad: 90, camaraFrontal: true),
      titulo: 'Seleccionar avatar',
    );
    if (!mounted) return;
    if (resultado.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(resultado.error!),
        backgroundColor: StyleMeTheme.error,
      ));
    }
    final foto = resultado.archivos.firstOrNull;
    if (foto == null) return;

    setState(() => _subiendoAvatar = true);
    final ok = await context.read<AuthController>().subirAvatar(foto);
    if (!mounted) return;
    setState(() => _subiendoAvatar = false);

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Avatar actualizado' : 'Error al subir el avatar'),
      backgroundColor: ok ? _naranja : StyleMeTheme.error,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final authCtrl = context.watch<AuthController>();
    final totales = context.watch<TotalesController>();
    final usuario = authCtrl.usuario;

    return Scaffold(
      backgroundColor: StyleMeTheme.background,
      appBar: GlassAppBar(
        title: 'Perfil',
        actions: [
          IconButton(
            icon: const Icon(Icons.logout, color: StyleMeTheme.error),
            onPressed: () => _confirmarCerrarSesion(context),
            tooltip: 'Cerrar sesión',
          ),
        ],
      ),
      body: usuario == null
          ? (authCtrl.cargandoPerfil
              ? const Center(child: CircularProgressIndicator(color: StyleMeTheme.primary))
              : _buildSinUsuario(context, authCtrl))
          : RefreshIndicator(
              color: _naranja,
              onRefresh: _refrescar,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                child: Column(
          children: [
            // Avatar y nombre
            FadeSlideIn(
             child: GlassCard(
              radius: 20,
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  // Avatar con foto (o inicial como fallback) + badge de cámara
                  GestureDetector(
                    onTap: _subiendoAvatar ? null : _seleccionarAvatar,
                    child: Stack(
                      children: [
                        Container(
                          width: 80,
                          height: 80,
                          decoration: const BoxDecoration(
                            gradient: StyleMeTheme.gradientePrimario,
                            shape: BoxShape.circle,
                            boxShadow: StyleMeTheme.naranjaGlow,
                          ),
                          child: ClipOval(
                            child: authCtrl.fotoAvatarUrlCompleta != null
                                ? Image.network(
                                    authCtrl.fotoAvatarUrlCompleta!,
                                    fit: BoxFit.cover,
                                    width: 80,
                                    height: 80,
                                    errorBuilder: (_, __, ___) => Center(
                                      child: Text(
                                        usuario.inicial,
                                        style: GoogleFonts.poppins(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  )
                                : Center(
                                    child: Text(
                                      usuario.inicial,
                                      style: GoogleFonts.poppins(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                          ),
                        ),
                        // Indicador de carga sobre el avatar
                        if (_subiendoAvatar)
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                              ),
                              child: const Center(
                                child: SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        // Badge de cámara
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: _naranja,
                              shape: BoxShape.circle,
                              border: Border.all(color: StyleMeTheme.surface, width: 2),
                            ),
                            child: const Icon(Icons.camera_alt, color: Colors.white, size: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    usuario.nombre,
                    style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    usuario.email,
                    style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: StyleMeTheme.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      usuario.genero,
                      style: GoogleFonts.poppins(color: StyleMeTheme.primary, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
             ),
            ),

            const SizedBox(height: 16),

            // Estadísticas
            FadeSlideIn(
              delay: const Duration(milliseconds: 140),
              child: Row(
                children: [
                  Expanded(child: _statCard('Prendas', _total(totales.prendas), Icons.checkroom, onTap: widget.abrirArmario)),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard('Outfits', _total(totales.outfits), Icons.auto_awesome,
                      onTap: () => widget.abrirHistorial('all'))),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard('Guardados', _total(totales.guardados), Icons.bookmark,
                      onTap: () => widget.abrirHistorial('saved'))),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // Opciones del perfil
            FadeSlideIn(
              delay: const Duration(milliseconds: 200),
              child: Column(
                children: [
                  _opcionCard(
                    'Mi armario',
                    Icons.checkroom_outlined,
                    subtitulo: '${_total(totales.prendas)} prendas',
                    onTap: widget.abrirArmario,
                  ),
                  const SizedBox(height: 10),
                  _opcionCard(
                    'Historial de outfits',
                    Icons.history_outlined,
                    subtitulo: '${_total(totales.outfits)} outfits',
                    onTap: () => widget.abrirHistorial('all'),
                  ),
                  const SizedBox(height: 10),
                  _opcionCard(
                    'Acerca de StyleMe',
                    Icons.info_outline,
                    subtitulo: 'Trabajo de Grado - UMB',
                    onTap: () => _mostrarAcercaDe(context),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 28),

            // Botón cerrar sesión
            GestureDetector(
              onTap: () => _confirmarCerrarSesion(context),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: StyleMeTheme.error.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: StyleMeTheme.error.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.logout, color: StyleMeTheme.error, size: 18),
                    const SizedBox(width: 10),
                    Text('Cerrar sesión', style: GoogleFonts.poppins(color: StyleMeTheme.error, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildSinUsuario(BuildContext context, AuthController authCtrl) {
    return RefreshIndicator(
      color: _naranja,
      onRefresh: () => authCtrl.refrescarPerfil(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.6,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.wifi_off, color: StyleMeTheme.textSecondary, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    authCtrl.mensajeErrorPerfil ?? 'No se pudo cargar tu perfil',
                    style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () => authCtrl.refrescarPerfil(),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Reintentar'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _naranja,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statCard(String label, String valor, IconData icono, {VoidCallback? onTap}) {
    return GlassCard(
      radius: 14,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: StyleMeTheme.primary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icono, color: StyleMeTheme.primary, size: 18),
          ),
          const SizedBox(height: 8),
          Text(valor, style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontSize: 20, fontWeight: FontWeight.bold)),
          Text(label, style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _opcionCard(String titulo, IconData icono, {String? subtitulo, VoidCallback? onTap}) {
    return GlassCard(
      radius: 14,
      padding: const EdgeInsets.all(16),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: StyleMeTheme.primary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
            child: Icon(icono, color: StyleMeTheme.primary, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titulo, style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontWeight: FontWeight.w500)),
                if (subtitulo != null)
                  Text(subtitulo, style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 12)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: StyleMeTheme.textSecondary, size: 18),
        ],
      ),
    );
  }

  // "–" mientras no haya cargado nunca.
  String _total(int? valor) => valor?.toString() ?? '–';

  void _confirmarCerrarSesion(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: StyleMeTheme.surface,
        title: Text('Cerrar sesión', style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontWeight: FontWeight.bold)),
        content: Text('¿Deseas cerrar sesión?', style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar', style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary))),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await cerrarSesion();
            },
            child: Text('Cerrar sesión', style: GoogleFonts.poppins(color: StyleMeTheme.error, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  void _mostrarAcercaDe(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: StyleMeTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('StyleMe', style: GoogleFonts.poppins(color: StyleMeTheme.primary, fontWeight: FontWeight.bold, fontSize: 22)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Recomendación inteligente de outfits con Machine Learning', style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontSize: 13)),
            const SizedBox(height: 12),
            _infoItem('Universidad', 'Manuela Beltrán'),
            _infoItem('Ciudad', 'Bogotá, Colombia'),
            _infoItem('Versión', '1.0.0'),
            _infoItem('Modelos ML', 'YOLOv8 + KMeans + Co-ocurrencia'),
            _infoItem('Dataset', 'Clothing-Detection-6 (8,359 imgs)'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cerrar', style: GoogleFonts.poppins(color: StyleMeTheme.primary, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _infoItem(String label, String valor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Text('$label: ', style: GoogleFonts.poppins(color: StyleMeTheme.textSecondary, fontSize: 12)),
          Expanded(child: Text(valor, style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary, fontSize: 12, fontWeight: FontWeight.w500))),
        ],
      ),
    );
  }
}
