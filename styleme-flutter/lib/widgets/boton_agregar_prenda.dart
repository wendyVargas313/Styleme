// StyleMe - Botón flotante (+) que abre "Agregar prenda" (Inicio y Armario)
import 'package:flutter/material.dart';
import 'package:styleme/app/routes.dart';
import 'package:styleme/config/theme.dart';

class BotonAgregarPrenda extends StatelessWidget {
  // Se llama al volver de la pantalla de agregar.
  final VoidCallback? alVolver;

  const BotonAgregarPrenda({super.key, this.alVolver});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: StyleMeTheme.naranjaGlow,
      ),
      child: FloatingActionButton(
        // Inicio y Armario conviven en la misma ruta: con la etiqueta por
        // defecto serían dos Hero iguales.
        heroTag: null,
        tooltip: 'Agregar prenda',
        onPressed: () async {
          await Navigator.pushNamed(context, AppRoutes.agregarPrenda);
          alVolver?.call();
        },
        backgroundColor: StyleMeTheme.primary,
        elevation: 0,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }
}
