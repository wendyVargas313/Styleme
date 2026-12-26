// StyleMe - Configuración principal de la aplicación MaterialApp
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:styleme/app/routes.dart';
import 'package:styleme/app/sesion.dart';
import 'package:styleme/config/theme.dart';
import 'package:styleme/controllers/agente_evento_controller.dart';
import 'package:styleme/controllers/auth_controller.dart';
import 'package:styleme/controllers/guardarropa_controller.dart';
import 'package:styleme/controllers/historial_controller.dart';
import 'package:styleme/controllers/recomendacion_controller.dart';
import 'package:styleme/controllers/totales_controller.dart';

class StyleMeApp extends StatelessWidget {
  const StyleMeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthController()),
        // Antes que los demás: avisan aquí cuando cambian prendas u outfits.
        ChangeNotifierProvider(create: (_) => TotalesController()),
        ChangeNotifierProvider(
          create: (ctx) => GuardarropaController(
              alCambiarTotales: ctx.read<TotalesController>().cargar),
        ),
        ChangeNotifierProvider(
          create: (ctx) => RecomendacionController(
              alCambiarTotales: ctx.read<TotalesController>().cargar),
        ),
        ChangeNotifierProvider(
          create: (ctx) => HistorialController(
              alCambiarTotales: ctx.read<TotalesController>().cargar),
        ),
        ChangeNotifierProvider(
          create: (ctx) => AgenteEventoController(
              alCambiarTotales: ctx.read<TotalesController>().cargar),
        ),
      ],
      child: MaterialApp(
        title: 'StyleMe',
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: messengerKey,
        debugShowCheckedModeBanner: false,
        theme: StyleMeTheme.tema,
        initialRoute: AppRoutes.splash,
        routes: AppRoutes.rutas,
      ),
    );
  }
}
