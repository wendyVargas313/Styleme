// StyleMe - Controller de Autenticación (Provider)
import 'dart:developer' as developer;
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:styleme/config/api_config.dart';
import 'package:styleme/controllers/mixins/recarga_inteligente.dart';
import 'package:styleme/models/user_model.dart';
import 'package:styleme/services/auth_service.dart';
import 'package:styleme/services/storage_service.dart';

enum AuthEstado { inicial, cargando, autenticado, noAutenticado, error }

class AuthController extends ChangeNotifier with RecargaInteligente {
  final AuthService _authService = AuthService();
  final StorageService _storage = StorageService();

  AuthEstado _estado = AuthEstado.inicial;
  UserModel? _usuario;
  String? _mensajeError;
  int? _fotoVersion;
  String? _mensajeErrorPerfil;
  // Flag propio para refrescarPerfil, separado de _estado/AuthEstado (que
  // pertenece al flujo de login/splash y no debe tocarse aquí).
  bool _cargandoPerfil = false;

  AuthEstado get estado => _estado;
  UserModel? get usuario => _usuario;
  String? get mensajeError => _mensajeError;
  bool get estaAutenticado => _estado == AuthEstado.autenticado;
  String? get mensajeErrorPerfil => _mensajeErrorPerfil;
  bool get cargandoPerfil => _cargandoPerfil;

  // Recarga el perfil solo si hace falta (nunca cargó, la última falló, o
  // pasaron más de 30s). Si ya hay una carga en curso, no dispara otra.
  Future<void> refrescarSiHaceFalta() async {
    if (_cargandoPerfil) return;
    if (haceFaltaRecargar) await refrescarPerfil();
  }

  static const _limiteValidacion = Duration(seconds: 5);

  // Verifica si hay sesión guardada al iniciar la app y la valida contra el
  // backend. Solo un 401 la descarta: sin red, con timeout o ante un 5xx se
  // entra con los datos guardados.
  Future<void> verificarSesion() async {
    _estado = AuthEstado.cargando;
    notifyListeners();

    try {
      final haySession = await _storage.haySesionActiva();
      if (haySession) {
        _usuario = await _storage.getUsuario();
        _estado = await _tokenRechazado()
            ? AuthEstado.noAutenticado
            : AuthEstado.autenticado;
      } else {
        _estado = AuthEstado.noAutenticado;
      }
    } catch (_) {
      _estado = AuthEstado.noAutenticado;
    }
    notifyListeners();
  }

  Future<bool> _tokenRechazado() async {
    try {
      _usuario = await _authService.obtenerPerfil().timeout(_limiteValidacion);
      return false;
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 401) return true;
      developer.log('Sesión sin validar: ${e.runtimeType}', name: '[Auth]');
      // El 401 pudo llegar justo en el límite y haber borrado la sesión.
      return !await _storage.haySesionActiva();
    }
  }

  // Registro de nuevo usuario
  Future<bool> registro({
    required String nombre,
    required String email,
    required String password,
    required String genero,
  }) async {
    _estado = AuthEstado.cargando;
    _mensajeError = null;
    notifyListeners();

    try {
      final respuesta = await _authService.registro(
        nombre: nombre,
        email: email,
        password: password,
        genero: genero,
      );
      _usuario = UserModel.fromJson(respuesta['usuario']);
      _estado = AuthEstado.autenticado;
      notifyListeners();
      return true;
    } catch (e) {
      _mensajeError = _parsearError(e);
      _estado = AuthEstado.error;
      notifyListeners();
      return false;
    }
  }

  // Inicio de sesión
  Future<bool> login({
    required String email,
    required String password,
  }) async {
    _estado = AuthEstado.cargando;
    _mensajeError = null;
    notifyListeners();

    try {
      final respuesta = await _authService.login(email: email, password: password);
      _usuario = UserModel.fromJson(respuesta['usuario']);
      _estado = AuthEstado.autenticado;
      notifyListeners();
      return true;
    } catch (e) {
      _mensajeError = _parsearError(e);
      _estado = AuthEstado.error;
      notifyListeners();
      return false;
    }
  }

  // Refrescar perfil del usuario
  Future<void> refrescarPerfil() async {
    _cargandoPerfil = true;
    notifyListeners();

    try {
      _usuario = await _authService.obtenerPerfil();
      _mensajeErrorPerfil = null;
      registrarCargaExitosa();
    } catch (e) {
      developer.log('No se pudo refrescar el perfil: $e', name: '[Perfil]');
      registrarCargaFallida();
      _mensajeErrorPerfil = 'No se pudo cargar tu perfil';
    } finally {
      _cargandoPerfil = false;
      notifyListeners();
    }
  }

  // Sube la foto para Try-On (foto_perfil en el backend) y actualiza el usuario en memoria
  Future<bool> subirFotoPerfil(File foto) async {
    try {
      final url = await _authService.subirFotoPerfil(foto);
      // Evict de la imagen vieja del caché (la URL es fija, hay que forzar recarga)
      final urlCompleta = '${ApiConfig.baseUrl}$url';
      await NetworkImage(urlCompleta).evict();
      _usuario = _usuario?.copyWith(fotoPerfilUrl: url);
      await _storage.guardarUsuario(_usuario!);
      _fotoVersion = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
      return true;
    } catch (e) {
      _mensajeError = 'Error subiendo foto: ${e.toString()}';
      notifyListeners();
      return false;
    }
  }

  // Sube el avatar y actualiza el usuario en memoria
  Future<bool> subirAvatar(File foto) async {
    try {
      final url = await _authService.subirAvatar(foto);
      // Evict de la imagen vieja del caché (la URL es fija, hay que forzar recarga)
      final urlCompleta = '${ApiConfig.baseUrl}$url';
      await NetworkImage(urlCompleta).evict();
      _usuario = _usuario?.copyWith(fotoAvatarUrl: url);
      await _storage.guardarUsuario(_usuario!);
      _fotoVersion = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
      return true;
    } catch (e) {
      _mensajeError = 'Error subiendo avatar: ${e.toString()}';
      notifyListeners();
      return false;
    }
  }

  // Obtiene la URL completa del avatar del usuario actual
  String? get fotoAvatarUrlCompleta {
    final base = _usuario?.fotoAvatarUrlCompleta(ApiConfig.baseUrl);
    if (base == null) return null;
    return _fotoVersion != null ? '$base?t=$_fotoVersion' : base;
  }

  // Cerrar sesión
  Future<void> cerrarSesion() async {
    await _authService.cerrarSesion();
    _usuario = null;
    _estado = AuthEstado.noAutenticado;
    notifyListeners();
  }

  // Parsea el error de Dio a mensaje legible
  String _parsearError(dynamic e) {
    if (e.toString().contains('409')) return 'El email ya está registrado';
    if (e.toString().contains('401')) return 'Credenciales incorrectas';
    if (e.toString().contains('SocketException') ||
        e.toString().contains('Connection refused')) {
      return 'No se puede conectar al servidor. Verifica tu conexión.';
    }
    return 'Ocurrió un error. Intenta de nuevo.';
  }
}
