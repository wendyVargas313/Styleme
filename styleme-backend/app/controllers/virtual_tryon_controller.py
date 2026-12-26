# app/controllers/virtual_tryon_controller.py

import logging

from fastapi import APIRouter, HTTPException, Depends
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.config.database import get_db
from app.schemas.virtual_tryon_schema import (
    VirtualTryOnRequest,
    VirtualTryOnResponse,
)
from app.ml.ml_agent import ml_agent
from app.models.espacio_prenda import DESCONOCIDO, categoria_tryon, espacio_de
from app.models.tipo_prenda import etiqueta_tipo
from app.services.imagen_service import normalizar_orientacion
from app.services.virtual_tryon_service import VirtualTryOnService

logger = logging.getLogger(__name__)


async def validar_prenda_de_vestir(prenda_bytes: bytes) -> None:
    """
    Lanza 400 si la foto no es de una prenda de vestir: CatVTON no admite
    calzado ni accesorios. El tipo lo detecta YOLO, porque en la pantalla de
    Try-on el usuario sube una foto suelta.
    """
    try:
        deteccion = await ml_agent.procesar_imagen(
            normalizar_orientacion(prenda_bytes), clasificar_color=False
        )
    except Exception as e:
        logger.warning(f"Try-on: no se pudo leer la foto de la prenda: {type(e).__name__}")
        raise HTTPException(status_code=400, detail="No se pudo leer la foto de la prenda. Prueba con otra.")

    tipo = deteccion.get("tipo")
    if categoria_tryon(tipo):
        return
    if espacio_de(tipo) == DESCONOCIDO:
        detail = (
            "No reconocimos una prenda de vestir en la foto. Prueba con otra "
            "donde se vea completa, sobre un fondo liso."
        )
    else:
        detail = (
            f"La foto parece ser de {etiqueta_tipo(tipo).lower()}. El probador virtual solo "
            "funciona con prendas de vestir: camisas, abrigos, pantalones, faldas o vestidos."
        )
    raise HTTPException(status_code=400, detail=detail)


async def generar_tryon_multipart(
    persona_bytes: bytes,
    prenda_bytes: bytes,
    categoria: str,
    db: AsyncIOMotorDatabase,
) -> VirtualTryOnResponse:
    """
    Genera virtual try-on a partir de bytes de imagen directos.
    Usado por el endpoint multipart de Flutter.
    """
    try:
        if categoria not in ["upper", "lower", "dresses"]:
            raise HTTPException(
                status_code=400,
                detail="La categoría debe ser 'upper', 'lower' o 'dresses'"
            )

        service = VirtualTryOnService(db)
        resultado = await service.generar_tryon_desde_bytes(
            persona_bytes=persona_bytes,
            prenda_bytes=prenda_bytes,
            categoria=categoria
        )

        return VirtualTryOnResponse(
            ok=True,
            imagen_resultado=resultado["imagen_resultado"],
            tiempo_inferencia_catvton=resultado.get("tiempo_inferencia_catvton"),
            tiempo_total_backend=resultado.get("tiempo_total_backend")
        )

    except HTTPException:
        raise
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except RuntimeError as e:
        raise HTTPException(status_code=502, detail=str(e))
    except Exception as e:
        raise HTTPException(
            status_code=500,
            detail=f"Error interno generando virtual try-on: {str(e)}"
        )


router = APIRouter(
    prefix="/virtual-tryon",
    tags=["Virtual Try-On"]
)


@router.post(
    "/generar",
    response_model=VirtualTryOnResponse,
    summary="Generar imagen virtual try-on con CatVTON"
)
async def generar_virtual_tryon(
    request: VirtualTryOnRequest,
    db: AsyncIOMotorDatabase = Depends(get_db)
):
    """
    Endpoint que recibe desde Flutter:
    - persona_file_id: ID GridFS de la foto del usuario
    - prenda_file_id: ID GridFS de la imagen de la prenda
    - categoria: upper | lower | dresses

    Luego:
    - descarga las imágenes desde MongoDB GridFS
    - llama al microservicio CatVTON en Colab/ngrok
    - retorna la imagen generada en base64
    """

    try:
        if db is None:
            raise RuntimeError("La conexión a MongoDB no está disponible")

        service = VirtualTryOnService(db)

        resultado = await service.generar_tryon(
            persona_file_id=request.persona_file_id,
            prenda_file_id=request.prenda_file_id,
            categoria=request.categoria
        )

        return VirtualTryOnResponse(
            ok=True,
            imagen_resultado=resultado["imagen_resultado"],
            tiempo_inferencia_catvton=resultado.get("tiempo_inferencia_catvton"),
            tiempo_total_backend=resultado.get("tiempo_total_backend")
        )

    except ValueError as e:
        raise HTTPException(
            status_code=400,
            detail=str(e)
        )

    except RuntimeError as e:
        raise HTTPException(
            status_code=502,
            detail=str(e)
        )

    except Exception as e:
        raise HTTPException(
            status_code=500,
            detail=f"Error interno generando virtual try-on: {str(e)}"
        )


@router.get(
    "/health",
    summary="Verificar estado del módulo virtual try-on"
)
async def health_virtual_tryon():
    """
    Endpoint simple para verificar que el controller está registrado.
    """

    return {
        "ok": True,
        "modulo": "virtual_tryon",
        "mensaje": "Controller virtual try-on activo"
    }