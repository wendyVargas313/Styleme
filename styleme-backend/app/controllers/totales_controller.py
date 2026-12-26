# StyleMe - Controlador de los totales del perfil
import asyncio

from app.controllers.guardarropa_controller import filtro_prendas_activas
from app.controllers.historial_controller import filtro_historial


async def obtener_totales(usuario_id: str, db) -> dict:
    """
    Totales del usuario sin filtros. Usa las mismas consultas que las listas
    del armario y del historial, para que cada número coincida con su lista.
    """
    prendas, outfits, guardados = await asyncio.gather(
        db.prendas.count_documents(filtro_prendas_activas(usuario_id)),
        db.outfits.count_documents(filtro_historial(usuario_id)),
        db.outfits.count_documents(filtro_historial(usuario_id, "saved")),
    )
    return {"prendas": prendas, "outfits": outfits, "guardados": guardados}
