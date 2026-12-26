# app/models/espacio_prenda.py
"""
Espacio que ocupa en un outfit cada una de las 20 clases del modelo YOLO.
Única fuente de verdad: reemplaza al mapa "grupos" del .pkl del recomendador.
"""

SUPERIOR = "superior"
INFERIOR = "inferior"
PIEZA_UNICA = "pieza_unica"
ABRIGO = "abrigo"
CALZADO = "calzado"
ACCESORIO = "accesorio"
DESCONOCIDO = "desconocido"

ESPACIO_POR_TIPO = {
    "T-shirt": SUPERIOR,
    "blouse": SUPERIOR,
    "body": SUPERIOR,
    "hoodie": SUPERIOR,
    "long sleeve": SUPERIOR,
    "polo": SUPERIOR,
    "shirt": SUPERIOR,
    "top": SUPERIOR,
    "undershirt": SUPERIOR,
    "pants": INFERIOR,
    "shorts": INFERIOR,
    "skirt": INFERIOR,
    "dress": PIEZA_UNICA,
    "blazer": ABRIGO,
    "outwear": ABRIGO,
    "shoe": CALZADO,
    "glove": ACCESORIO,
    "hat": ACCESORIO,
    "not sure": DESCONOCIDO,
    "other": DESCONOCIDO,
}


# Categoría de CatVTON por espacio. Lo que no está aquí (calzado, accesorio y
# desconocido) nunca se envía al probador virtual.
CATEGORIA_TRYON_POR_ESPACIO = {
    SUPERIOR: "upper",
    ABRIGO: "upper",
    INFERIOR: "lower",
    PIEZA_UNICA: "dresses",
}


def espacio_de(tipo) -> str:
    """Espacio de un tipo de prenda; "desconocido" si no está en el mapa."""
    return ESPACIO_POR_TIPO.get(tipo, DESCONOCIDO)


def categoria_tryon(tipo) -> str | None:
    """Categoría de CatVTON de un tipo, o None si no es una prenda de vestir."""
    return CATEGORIA_TRYON_POR_ESPACIO.get(espacio_de(tipo))


TIPOS_VESTIBLES = [t for t in ESPACIO_POR_TIPO if categoria_tryon(t)]


def conflicto_de_espacios(tipos) -> str | None:
    """
    Motivo por el que un conjunto de tipos no puede formar un outfit, o None
    si es válido. Las prendas "desconocido" no ocupan espacio.
    """
    espacios = [e for e in map(espacio_de, tipos) if e != DESCONOCIDO]
    repetidos = sorted({e for e in espacios if espacios.count(e) > 1})
    if repetidos:
        return f"repite espacio: {repetidos}"
    if PIEZA_UNICA in espacios and (SUPERIOR in espacios or INFERIOR in espacios):
        return "mezcla pieza única con superior o inferior"
    return None
