// StyleMe - Servicio único para elegir fotos (cámara o galería)
import 'dart:developer' as developer;
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:styleme/config/theme.dart';

// Lo que cambia de una pantalla a otra. Sin ladoMaximo no se reduce la foto.
class OpcionesFoto {
  final int calidad;
  final double? ladoMaximo;
  final bool camaraFrontal;

  const OpcionesFoto({
    required this.calidad,
    this.ladoMaximo,
    this.camaraFrontal = false,
  });

  // Fotos de prendas que analiza YOLO (agregar prenda e invitado).
  static const prenda = OpcionesFoto(calidad: 85, ladoMaximo: 1080);
}

// Cancelar no es un error: deja `archivos` vacío y `error` en null.
class ResultadoFotos {
  final List<File> archivos;
  // El selector devolvió más fotos que el máximo pedido.
  final bool recortadas;
  // Mensaje listo para mostrar.
  final String? error;

  const ResultadoFotos(this.archivos, {this.recortadas = false, this.error});
}

class ImageService {
  static final ImagePicker _picker = ImagePicker();

  static Future<ResultadoFotos> desdeCamara(OpcionesFoto opciones) {
    return _elegir(() async {
      final foto = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: opciones.ladoMaximo,
        maxHeight: opciones.ladoMaximo,
        imageQuality: opciones.calidad,
        preferredCameraDevice:
            opciones.camaraFrontal ? CameraDevice.front : CameraDevice.rear,
      );
      return [if (foto != null) foto];
    });
  }

  static Future<ResultadoFotos> desdeGaleria(OpcionesFoto opciones, {int max = 1}) {
    return _elegir(max: max, () async {
      // image_picker exige limit >= 2 en la selección múltiple
      if (max > 1) {
        return _picker.pickMultiImage(
          maxWidth: opciones.ladoMaximo,
          maxHeight: opciones.ladoMaximo,
          imageQuality: opciones.calidad,
          limit: max,
        );
      }
      final foto = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: opciones.ladoMaximo,
        maxHeight: opciones.ladoMaximo,
        imageQuality: opciones.calidad,
      );
      return [if (foto != null) foto];
    });
  }

  // Pregunta "Cámara o Galería" en una hoja inferior y devuelve lo elegido.
  // Sin título muestra solo el asa superior.
  static Future<ResultadoFotos> preguntarYElegir(
    BuildContext context,
    OpcionesFoto opciones, {
    int max = 1,
    String? titulo,
  }) async {
    final fuente = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: StyleMeTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _HojaFuente(titulo: titulo),
    );
    switch (fuente) {
      case null:
        return const ResultadoFotos([]);
      case ImageSource.camera:
        return desdeCamara(opciones);
      case ImageSource.gallery:
        return desdeGaleria(opciones, max: max);
    }
  }

  static Future<ResultadoFotos> _elegir(
    Future<List<XFile>> Function() abrir, {
    int max = 1,
  }) async {
    try {
      final elegidas = await abrir();
      final archivos = <File>[];
      for (final foto in elegidas.take(max)) {
        archivos.add(await _enderezar(File(foto.path)));
      }
      return ResultadoFotos(archivos, recortadas: elegidas.length > max);
    } on PlatformException catch (e) {
      developer.log('No se pudo elegir la foto: ${e.code}', name: 'ImageService');
      return ResultadoFotos(const [], error: _mensajeDe(e.code));
    } catch (e) {
      developer.log('No se pudo elegir la foto: $e', name: 'ImageService');
      return ResultadoFotos(const [], error: _mensajeDe(''));
    }
  }

  static String _mensajeDe(String codigo) {
    switch (codigo) {
      case 'camera_access_denied':
      case 'camera_access_restricted':
        return 'StyleMe no tiene permiso para usar la cámara. Actívalo en los '
            'ajustes del teléfono o elige una foto de la galería.';
      case 'photo_access_denied':
      case 'photo_access_restricted':
        return 'StyleMe no tiene permiso para ver tus fotos. Actívalo en los '
            'ajustes del teléfono.';
      case 'no_available_camera':
        return 'No encontramos una cámara en este dispositivo.';
      default:
        return 'No se pudo abrir la foto. Intenta de nuevo.';
    }
  }

  // Solo reescribe la foto si su EXIF dice que está girada.
  static Future<File> _enderezar(File foto) async {
    final bytes = await foto.readAsBytes();
    final girada = await compute(_estaGirada, bytes);
    if (!girada) return foto;
    final derecha = File(
      '${Directory.systemTemp.path}/styleme_foto_'
      '${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    return derecha.writeAsBytes(await corregirOrientacion(foto));
  }

  static bool _estaGirada(Uint8List bytes) {
    try {
      return (img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1) != 1;
    } catch (_) {
      return false;
    }
  }

  // Lee un archivo de imagen, hornea la orientación EXIF en los píxeles
  // y re-codifica a JPG. Si la imagen no se puede decodificar, hace
  // fallback a los bytes originales sin romper el flujo.
  static Future<Uint8List> corregirOrientacion(File archivo) async {
    final bytesOriginales = await archivo.readAsBytes();

    // En otro isolate: decodificar una foto congela la pantalla.
    final corregidos = await compute(_hornearOrientacion, bytesOriginales);
    if (corregidos == null) {
      developer.log(
        'No se pudo decodificar la imagen (${archivo.path}); '
        'se usan los bytes originales sin corregir orientación EXIF.',
        name: 'ImageService',
        level: 900,
      );
      return bytesOriginales;
    }
    return corregidos;
  }

  static Uint8List? _hornearOrientacion(Uint8List bytes) {
    try {
      final imagen = img.decodeImage(bytes);
      if (imagen == null) return null;
      return img.encodeJpg(img.bakeOrientation(imagen), quality: 90);
    } catch (_) {
      return null;
    }
  }
}

class _HojaFuente extends StatelessWidget {
  const _HojaFuente({this.titulo});

  final String? titulo;

  @override
  Widget build(BuildContext context) {
    final titulo = this.titulo;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (titulo != null)
              Text(titulo,
                  style: GoogleFonts.poppins(
                      color: StyleMeTheme.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 16))
            else
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: StyleMeTheme.textSecondary.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            const SizedBox(height: 16),
            _opcion(context, Icons.camera_alt, 'Cámara', ImageSource.camera),
            _opcion(context, Icons.photo_library, 'Galería', ImageSource.gallery),
          ],
        ),
      ),
    );
  }

  Widget _opcion(BuildContext context, IconData icono, String texto, ImageSource fuente) {
    return ListTile(
      leading: Icon(icono, color: StyleMeTheme.primary),
      title: Text(texto, style: GoogleFonts.poppins(color: StyleMeTheme.textPrimary)),
      onTap: () => Navigator.pop(context, fuente),
    );
  }
}
