// StyleMe - Servicio HTTP con Dio
import 'package:dio/dio.dart';
import 'package:styleme/config/api_config.dart';
import 'package:styleme/services/storage_service.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  late final Dio _dio;

  void init() {
    _dio = Dio(BaseOptions(
      baseUrl: ApiConfig.baseUrl,
      connectTimeout: const Duration(milliseconds: ApiConfig.connectTimeout),
      receiveTimeout: const Duration(milliseconds: ApiConfig.receiveTimeout),
      headers: {'Content-Type': 'application/json'},
    ));

    _dio.interceptors.add(interceptorSesion());
  }

  // Cierra la sesión y lleva al login; la asigna main.dart.
  Future<void> Function()? alExpirarSesion;

  // Aquí un 401 significa otra cosa (credenciales incorrectas) o no hay sesión.
  static const _rutasSinSesion = {
    ApiConfig.login,
    ApiConfig.registro,
    ApiConfig.invitadoProbar,
  };

  String? _tokenExpirado;
  Future<void>? _cierre;

  // Agrega el JWT a cada petición y maneja su vencimiento. Lo comparten
  // todos los clientes Dio de la app.
  Interceptor interceptorSesion() => InterceptorsWrapper(
        onRequest: (options, handler) async {
          final token = await StorageService().getToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          return handler.next(options);
        },
        onError: (error, handler) async {
          if (error.response?.statusCode == 401) {
            await _revisarSesion(error.requestOptions);
          }
          return handler.next(error);
        },
      );

  // Cierra la sesión una sola vez, y solo si el token rechazado es el
  // vigente: un 401 tardío de una sesión anterior se ignora.
  Future<void> _revisarSesion(RequestOptions peticion) async {
    if (_rutasSinSesion.contains(peticion.path)) return;
    final cabecera = peticion.headers['Authorization'];
    if (cabecera == null) return;

    final vigente = await StorageService().getToken();
    if (cabecera == 'Bearer $vigente' && cabecera != _tokenExpirado) {
      _tokenExpirado = cabecera as String;
      _cierre = alExpirarSesion?.call();
    }
    // Las demás esperan el mismo cierre, para que su pantalla ya no exista
    // cuando reciban el error.
    if (cabecera == _tokenExpirado) await _cierre;
  }

  // ── GET ───────────────────────────────────────────────
  Future<Response> get(
    String url, {
    Map<String, dynamic>? queryParams,
  }) async {
    return await _dio.get(url, queryParameters: queryParams);
  }

  // ── POST ──────────────────────────────────────────────
  // receiveTimeout es opcional, igual que en postFormData.
  Future<Response> post(
    String url, {
    dynamic data,
    Duration? receiveTimeout,
  }) async {
    return await _dio.post(
      url,
      data: data,
      options: receiveTimeout == null ? null : Options(receiveTimeout: receiveTimeout),
    );
  }

  // ── POST Multipart (para subir imágenes) ──────────────
  // receiveTimeout es opcional: solo sobreescribe el timeout global
  // (ApiConfig.receiveTimeout) para esta petición puntual.
  Future<Response> postFormData(
    String url,
    FormData formData, {
    Duration? sendTimeout,
    Duration? receiveTimeout,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    return await _dio.post(
      url,
      data: formData,
      onSendProgress: onSendProgress,
      cancelToken: cancelToken,
      options: Options(
        contentType: 'multipart/form-data',
        sendTimeout: sendTimeout,
        receiveTimeout: receiveTimeout,
      ),
    );
  }

  // ── PATCH ─────────────────────────────────────────────
  Future<Response> patch(
    String url, {
    dynamic data,
  }) async {
    return await _dio.patch(url, data: data);
  }

  // ── DELETE ────────────────────────────────────────────
  Future<Response> delete(String url) async {
    return await _dio.delete(url);
  }

  // ── GET bytes (para descargar imágenes, ej. foto guardada) ──
  Future<Response<List<int>>> getBytes(String url) async {
    return await _dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
  }

  // ── Crear FormData para subir imagen ──────────────────
  static FormData crearFormDataImagen({
    required String fieldName,
    required String rutaArchivo,
    required String nombreArchivo,
    Map<String, String>? campos,
  }) {
    final formData = FormData.fromMap({
      fieldName: MultipartFile.fromFileSync(
        rutaArchivo,
        filename: nombreArchivo,
      ),
      ...?campos,
    });
    return formData;
  }
}
