# StyleMe - Schemas Pydantic para Prenda
from pydantic import BaseModel, Field, field_validator
from typing import Optional

from app.models.momento import MOMENTOS_VALIDOS, MOMENTO_DEFAULT, normalizar_momento


class AgregarPrendaRequest(BaseModel):
    """Schema para agregar una prenda (datos del form junto a la imagen)."""
    momento: str = Field(MOMENTO_DEFAULT, description="Momento: soleado/lluvioso/ambos")
    notas: Optional[str] = Field("", max_length=500, description="Notas opcionales")

    @field_validator("momento")
    @classmethod
    def validar_momento(cls, v):
        normalizado = normalizar_momento(v)
        if normalizado is None:
            raise ValueError(f"Momento debe ser uno de: {MOMENTOS_VALIDOS}")
        return normalizado


class EditarPrendaRequest(BaseModel):
    """
    Corrección manual de una prenda. Todos los campos son opcionales: el que
    no venga (o venga null) no se toca. La validación de valores vive en
    guardarropa_controller.editar_prenda.
    """
    tipo: Optional[str] = Field(None, description="Clase YOLO en inglés (p. ej. 'shoe')")
    color: Optional[str] = Field(None, description="Uno de los 13 colores del clasificador")
    momento: Optional[str] = Field(None, description="soleado/lluvioso/ambos (acepta dia/noche)")


class PrendaResponse(BaseModel):
    """Schema de respuesta con datos de una prenda."""
    id: str
    tipo: str
    color: str
    momento: str
    confianza_yolo: float
    imagen_url: str
    notas: str
    veces_usado: int
    creado_en: str


class ListarPrendasResponse(BaseModel):
    """Schema de respuesta para listar prendas con paginación."""
    success: bool
    total: int
    page: int
    prendas: list


class StatsGuardarropaResponse(BaseModel):
    """Schema de respuesta para estadísticas del guardarropa."""
    total_prendas: int
    por_tipo: dict
    por_color: dict
    por_momento: dict
    prenda_mas_usada: Optional[dict]
    prendas_nunca_usadas: int
