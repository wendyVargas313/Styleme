// StyleMe - Controller de los totales del perfil (Provider)
import 'package:flutter/foundation.dart';
import 'package:styleme/config/api_config.dart';
import 'package:styleme/services/api_service.dart';

// Totales sin filtros (prendas activas, outfits del historial y guardados).
// Son null hasta la primera carga exitosa; si una carga falla se conservan
// los últimos valores.
class TotalesController extends ChangeNotifier {
  final ApiService _api = ApiService();

  int? _prendas;
  int? _outfits;
  int? _guardados;

  bool _cargando = false;
  bool _pendiente = false;
  // Al cerrar sesión se descarta la respuesta que siga en vuelo.
  int _sesion = 0;

  int? get prendas => _prendas;
  int? get outfits => _outfits;
  int? get guardados => _guardados;

  // Si ya hay una petición en curso, pide otra al terminar: la que está en
  // vuelo pudo contar antes del último cambio.
  Future<void> cargar() async {
    if (_cargando) {
      _pendiente = true;
      return;
    }
    _cargando = true;
    do {
      _pendiente = false;
      final sesion = _sesion;
      try {
        final response = await _api.get(ApiConfig.totales);
        final data = response.data as Map<String, dynamic>;
        if (sesion == _sesion) {
          _prendas = data['prendas'] as int;
          _outfits = data['outfits'] as int;
          _guardados = data['guardados'] as int;
          notifyListeners();
        }
      } catch (e) {
        debugPrint('[Totales] No se pudieron cargar: ${e.runtimeType}');
      }
    } while (_pendiente);
    _cargando = false;
  }

  void limpiar() {
    _sesion++;
    _prendas = _outfits = _guardados = null;
    notifyListeners();
  }
}
