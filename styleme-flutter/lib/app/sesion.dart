// StyleMe - Cierre de sesión (manual o por token vencido)
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:styleme/app/routes.dart';
import 'package:styleme/controllers/auth_controller.dart';
import 'package:styleme/controllers/totales_controller.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final messengerKey = GlobalKey<ScaffoldMessengerState>();

const mensajeSesionExpirada = 'Tu sesión expiró. Inicia sesión de nuevo.';

// Limpia la sesión y deja el login como única pantalla.
Future<void> cerrarSesion({String? mensaje}) async {
  final context = navigatorKey.currentContext;
  if (context == null) return;
  final auth = context.read<AuthController>();
  final totales = context.read<TotalesController>();

  await auth.cerrarSesion();
  totales.limpiar();

  // Sin transición: las pantallas anteriores se destruyen en el siguiente
  // cuadro y no alcanzan a mostrar sus propios errores.
  navigatorKey.currentState?.pushAndRemoveUntil(
    PageRouteBuilder(
      settings: const RouteSettings(name: AppRoutes.login),
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, __) => AppRoutes.rutas[AppRoutes.login]!(ctx),
    ),
    (_) => false,
  );
  messengerKey.currentState?.clearSnackBars();
  if (mensaje != null) {
    messengerKey.currentState?.showSnackBar(SnackBar(content: Text(mensaje)));
  }
  await WidgetsBinding.instance.endOfFrame;
}

// La llama ApiService ante un 401 del token vigente.
Future<void> sesionExpirada() => cerrarSesion(mensaje: mensajeSesionExpirada);
