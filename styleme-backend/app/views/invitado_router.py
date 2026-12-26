# StyleMe - Router del Modo Invitado
from fastapi import APIRouter, Depends, File, Form, UploadFile, status
from typing import List

from app.config.database import get_db
from app.models.momento import MOMENTO_DEFAULT
from app.controllers.invitado_controller import probar_como_invitado

router = APIRouter(prefix="/invitado", tags=["Modo Invitado"])


@router.post("/probar", status_code=status.HTTP_200_OK)
async def probar(
    imagenes: List[UploadFile] = File(..., description="Imágenes de prendas (máx 10)"),
    device_id: str = Form(..., description="Identificador único del dispositivo"),
    recortes: List[UploadFile] = File([], description="Recortes PNG sin fondo (opcionales)"),
    indices_recortes: List[int] = Form([], description="Foto a la que corresponde cada recorte"),
    momento: str = Form(MOMENTO_DEFAULT, description="Momento para el outfit: soleado/lluvioso/ambos"),
    db=Depends(get_db)
):
    """
    Modo invitado: prueba StyleMe sin registrarte.
    Límite: 1 uso por dispositivo cada 24 horas.
    Las imágenes no se guardan. Cada foto se procesa por separado: las que
    fallan vienen en fotos_fallidas con su índice y motivo.
    """
    return await probar_como_invitado(
        imagenes=imagenes,
        device_id=device_id,
        momento=momento,
        db=db,
        recortes=recortes,
        indices_recortes=indices_recortes
    )
