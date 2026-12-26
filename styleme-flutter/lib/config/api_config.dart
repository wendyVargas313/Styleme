// StyleMe - Configuración de la API Backend
class ApiConfig {
  // URL base del backend FastAPI
  // Cambiar a la IP del servidor en producción
  // static const String baseUrl = 'http://10.0.2.2:8000'; // Android emulador
  // static const String baseUrl = 'http://localhost:8000'; // Web / iOS simulator
  static const String baseUrl = 'http://localhost:8000'; // adb reverse

  static const String apiVersion = 'v1';
  static const String apiPrefix = '$baseUrl/api/$apiVersion';

  // Timeouts
  static const int connectTimeout = 30000;  // 30 segundos
  static const int receiveTimeout = 60000;  // 60 segundos (ML puede tardar)
  // Mayor que el máximo del backend para /outfits-ia (5 s + 150 s, ver
  // LIMITE_TOTAL_IA en recomendacion_controller.py)
  static const int outfitsIATimeout = 170000;
  // Prueba gratuita: el backend tarda unos 6 s con 10 fotos
  static const int invitadoTimeout = 45000;
  static const int tryonTimeout   = 180000; // 3 minutos (CatVTON inference)

  // Endpoints de Auth
  static const String registro      = '$apiPrefix/auth/registro';
  static const String login         = '$apiPrefix/auth/login';
  static const String perfil        = '$apiPrefix/auth/perfil';
  static const String totales       = '$apiPrefix/auth/perfil/totales';
  static const String fotoPerfil    = '$apiPrefix/auth/foto-perfil';
  static const String fotoAvatar    = '$apiPrefix/auth/foto-avatar';

  // Endpoints de Guardarropa
  static const String agregarPrenda = '$apiPrefix/guardarropa/agregar';
  static const String listarPrendas = '$apiPrefix/guardarropa/listar';
  static const String statsGuardarropa = '$apiPrefix/guardarropa/stats';
  static String eliminarPrenda(String id) => '$apiPrefix/guardarropa/$id';
  static String editarPrenda(String id) => '$apiPrefix/guardarropa/$id';

  // Endpoints de Recomendaciones
  static const String recomendarOutfit = '$apiPrefix/recomendar/outfit';
  static const String outfitDiario    = '$apiPrefix/recomendar/diario';
  static const String outfitsIA       = '$apiPrefix/recomendar/outfits-ia';

  // Endpoints de Historial
  static const String historial = '$apiPrefix/historial';
  static const String feedback = '$apiPrefix/historial/feedback';
  static String eliminarOutfit(String id) => '$apiPrefix/historial/$id';

  // Endpoints de Invitado
  static const String invitadoProbar = '$apiPrefix/invitado/probar';

  // Endpoints de Virtual Try-On
  static const String tryon = '$apiPrefix/tryon';
  static const String tryonHealth = '$apiPrefix/tryon/health';

  // Endpoints de Agente
  static const String agenteRecomendarEvento = '$apiPrefix/agente/recomendar-evento';
  static const String agenteRecomendaciones = '$apiPrefix/agente/recomendaciones';
  static String agenteRecomendacionDetalle(String id) => '$apiPrefix/agente/recomendaciones/$id';
  static String agenteGuardarOutfit(String recomendacionId, int indice) =>
      '$apiPrefix/agente/recomendaciones/$recomendacionId/outfits/$indice/guardar';
  static String agenteEliminarOutfit(String recomendacionId, int indice) =>
      '$apiPrefix/agente/recomendaciones/$recomendacionId/outfits/$indice';

  // Health check
  static const String health = '$apiPrefix/health';
}
