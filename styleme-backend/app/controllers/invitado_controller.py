# StyleMe - Controlador del Modo Invitado
import logging
import io
import traceback
from datetime import timedelta
from fastapi import HTTPException, status, UploadFile
from fastapi.concurrency import run_in_threadpool
from PIL import Image
from typing import List, Optional

from app.config.settings import settings
from app.config.tiempo import ahora_utc
from app.controllers.guardarropa_controller import generar_tarjeta_desde_recorte
from app.ml.ml_agent import ml_agent
from app.models.espacio_prenda import DESCONOCIDO, espacio_de
from app.models.momento import MOMENTOS_VALIDOS, normalizar_momento
from app.models.tipo_prenda import etiqueta_tipo
from app.services.imagen_service import normalizar_orientacion

logger = logging.getLogger(__name__)


async def probar_como_invitado(
    imagenes: List[UploadFile],
    device_id: str,
    momento: str,
    db,
    recortes: List[UploadFile] = (),
    indices_recortes: List[int] = ()
) -> dict:
    """
    Permite a un usuario invitado probar StyleMe sin registrarse.
    
    Restricciones:
    - 1 outfit por dispositivo cada 24 horas (un intento sin outfit no cuenta)
    - Máximo 10 imágenes
    - Las imágenes no se guardan
    
    Proceso:
    1. Verificar que device_id no haya usado la prueba en 24h
    2. Procesar cada imagen por separado: si una falla, las demás siguen
    3. Generar 1 outfit de prueba
    4. Registrar el uso si hubo outfit

    `recortes` son PNG sin fondo hechos en el celular (opcionales) y
    `indices_recortes` la foto de `imagenes` a la que corresponde cada uno.
    
    Returns:
        dict con prendas_detectadas, outfit_prueba y fotos_fallidas. Cada
        prenda y cada fallo traen "indice", la posición de su foto en
        `imagenes`. Sin outfit, success es False y mensaje dice qué hacer.
    """
    momento = normalizar_momento(momento)
    if momento is None:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Momento debe ser uno de: {MOMENTOS_VALIDOS}"
        )

    # Verificar límite de uso por dispositivo
    ahora = ahora_utc()
    registro_existente = await db.invitados.find_one({
        "device_id": device_id,
        "expira_en": {"$gt": ahora}
    })

    if registro_existente:
        tiempo_restante = registro_existente["expira_en"] - ahora
        horas_restantes = int(tiempo_restante.total_seconds() / 3600)
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"Ya usaste el modo invitado. Disponible en {horas_restantes} horas. "
                   f"¡Crea una cuenta gratis para acceso ilimitado!"
        )

    # Validar cantidad de imágenes
    if not imagenes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Debes enviar al menos 1 imagen"
        )

    if len(imagenes) > 10:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Máximo 10 imágenes en modo invitado"
        )

    logger.info(f"🔍 Invitado: {len(imagenes)} imágenes, momento={momento}, device={device_id[:8]}...")

    recorte_por_foto = dict(zip(indices_recortes, recortes))
    prendas_detectadas = []
    fotos_fallidas = []
    for indice, imagen in enumerate(imagenes):
        try:
            prenda = await _procesar_foto(imagen, recorte_por_foto.get(indice))
            prendas_detectadas.append({
                **prenda, "momento": momento, "id": f"invitado_{indice}", "indice": indice
            })
        except _FotoNoValida as e:
            fotos_fallidas.append({"indice": indice, "codigo": e.codigo, "motivo": e.motivo})
        except Exception as e:
            logger.error(f"Invitado: foto {indice} falló: {type(e).__name__}\n{traceback.format_exc()}")
            fotos_fallidas.append({
                "indice": indice,
                "codigo": "error",
                "motivo": "No pudimos procesar esta foto. Prueba con otra."
            })

    logger.info(f"📊 Invitado: {len(prendas_detectadas)} prendas, {len(fotos_fallidas)} fotos con fallo")

    prenda_base, complementos = await _armar_outfit(prendas_detectadas)

    # Solo gasta el límite diario un intento que terminó en outfit
    if complementos:
        await db.invitados.insert_one({
            "device_id": device_id,
            "usado_en": ahora,
            "expira_en": ahora + timedelta(hours=24),
            "n_prendas": len(prendas_detectadas)
        })
        mensaje = (
            "¿Te gustó StyleMe? ¡Crea tu cuenta gratis para guardar tu guardarropa "
            "y recibir recomendaciones personalizadas todos los días!"
        )
    else:
        mensaje = _que_falta(prendas_detectadas)

    outfit_prueba = None
    if prenda_base:
        outfit_prueba = {"prenda_base": prenda_base, "complementos": complementos}
        if not complementos:
            outfit_prueba["nota"] = mensaje

    return {
        "success": bool(complementos),
        "prendas_detectadas": prendas_detectadas,
        "outfit_prueba": outfit_prueba,
        "mensaje": mensaje,
        "fotos_fallidas": fotos_fallidas
    }


class _FotoNoValida(Exception):
    """Una foto que no se puede usar; las demás siguen."""

    def __init__(self, codigo: str, motivo: str):
        self.codigo = codigo
        self.motivo = motivo


def _validar_foto(contenido: bytes) -> bytes:
    """Comprueba peso y formato, y devuelve la foto ya enderezada."""
    if len(contenido) > settings.MAX_IMAGE_SIZE_BYTES:
        raise _FotoNoValida(
            "muy_pesada", f"La foto pesa demasiado (máximo {settings.MAX_IMAGE_SIZE_MB} MB)."
        )
    try:
        with Image.open(io.BytesIO(contenido)) as img:
            formato = img.format
            img.load()
    except Exception:
        raise _FotoNoValida("formato", "El archivo está dañado o no es una imagen.")
    if formato not in ("JPEG", "PNG"):
        raise _FotoNoValida("formato", "Formato no válido. Usa una foto JPG o PNG.")
    return normalizar_orientacion(contenido)


async def _procesar_foto(imagen: UploadFile, recorte: Optional[UploadFile]) -> dict:
    """Tipo y color de la prenda de una foto. Lanza _FotoNoValida si no sirve."""
    contenido = await run_in_threadpool(_validar_foto, await imagen.read())
    resultado = await ml_agent.procesar_imagen(contenido, clasificar_color=False)

    tipo = resultado.get("tipo", "other")
    if espacio_de(tipo) == DESCONOCIDO:
        raise _FotoNoValida(
            "no_reconocida",
            "No reconocimos una prenda. Usa una foto donde se vea completa y sola."
        )

    # Color sobre el recorte del celular; sin él, sobre el recorte de YOLO
    mascara = None
    if recorte is not None:
        try:
            _, mascara = await run_in_threadpool(
                generar_tarjeta_desde_recorte, await recorte.read()
            )
        except Exception as e:
            logger.warning(f"Invitado: recorte del dispositivo inválido: {type(e).__name__}")
    color, _, _ = await ml_agent.clasificar_color(mascara, resultado["imagen_recortada"])

    return {"tipo": tipo, "color": color, "confianza": resultado.get("confianza", 0.0)}


async def _armar_outfit(prendas: List[dict]) -> tuple:
    """
    (prenda base, complementos). La base es la que logra el outfit con más
    prendas; si empatan, la primera foto. Sin outfit posible, complementos
    queda vacío.
    """
    mejor = (prendas[0] if prendas else None, [])
    for base in prendas:
        complementos = await ml_agent.recomendar_outfit(
            base, [p for p in prendas if p is not base], top_k=3
        )
        if len(complementos) > len(mejor[1]):
            mejor = (base, complementos)
    return mejor


def _que_falta(prendas: List[dict]) -> str:
    """Qué debe hacer el invitado cuando no se pudo armar un outfit."""
    if not prendas:
        return (
            "No reconocimos prendas en tus fotos. Prueba con al menos 2, cada una "
            "con una sola prenda completa y sobre un fondo liso."
        )
    if len(prendas) == 1:
        return (
            f"Solo reconocimos una prenda ({etiqueta_tipo(prendas[0]['tipo']).lower()}). "
            "Agrega al menos otra que combine, por ejemplo una camiseta con un pantalón."
        )
    return (
        "Tus prendas son todas del mismo tipo y no forman un outfit. Agrega otra "
        "distinta, por ejemplo una camiseta con un pantalón."
    )
