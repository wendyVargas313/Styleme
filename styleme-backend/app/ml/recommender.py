# StyleMe - Wrapper del modelo de recomendación de outfits
import logging
import joblib
import random
from itertools import product
from pathlib import Path
from typing import List, Optional

from app.models.espacio_prenda import (
    ABRIGO, ACCESORIO, CALZADO, DESCONOCIDO, INFERIOR, PIEZA_UNICA, SUPERIOR,
    espacio_de
)
from app.models.momento import momento_de_prenda

logger = logging.getLogger(__name__)


class RecomendadorOutfits:
    """
    Wrapper del modelo de scoring basado en co-ocurrencia real.
    Modelo: modelo_recomendador_outfits.pkl
    Dataset: 316 pares reales de 2,909 imágenes del dataset

    Fórmula: score = 0.5×coocurrencia + 0.3×color + 0.2×momento
    Score compatibles: 0.707 | Score no compatibles: 0.208
    Separación: +0.499
    """

    def __init__(self):
        self.modelo_data = None
        self.cargado = False

    def cargar(self, ruta_modelo: str):
        """Carga el modelo de recomendación serializado con joblib."""
        try:
            ruta = Path(ruta_modelo)
            if not ruta.exists():
                raise FileNotFoundError(f"Modelo recomendador no encontrado en: {ruta_modelo}")

            self.modelo_data = joblib.load(str(ruta))
            self.cargado = True

            n_pares = self.modelo_data.get("n_pares_reales", 0)
            score_avg = self.modelo_data.get("score_compat_avg", 0.0)

            logger.info(f"✅ Modelo Recomendador cargado: {ruta_modelo}")
            logger.info(f"   Versión: {self.modelo_data.get('version', 'N/A')}")
            logger.info(f"   Pares reales: {n_pares}")
            logger.info(f"   Score compatible promedio: {score_avg:.3f}")

        except Exception as e:
            logger.error(f"❌ Error cargando modelo recomendador: {e}")
            raise

    def _score_momento(self, m1: str, m2: str) -> float:
        """
        Calcula compatibilidad entre dos momentos.
        1.0 si son iguales o si alguno de los dos es "ambos" (versátil,
        compatible con cualquier otro); 0.0 si uno es "soleado" y el otro
        "lluvioso".
        """
        if m1 == m2 or m1 == "ambos" or m2 == "ambos":
            return 1.0
        return 0.0

    def recomendar(
        self,
        prenda_base: dict,
        guardarropa: list,
        top_k: int = 3,
        combos_usados: Optional[set] = None
    ) -> list:
        """
        Completa un outfit a partir de la prenda base: máximo una prenda por
        espacio (contando la base), sin mezclar pieza única con superior o
        inferior. Si al armario le falta un espacio, el outfit queda
        incompleto.

        Args:
            prenda_base: Prenda base con tipo, color, momento
            guardarropa: Lista de prendas del usuario
            top_k: Número máximo de complementos; se llenan primero los
                esenciales (torso/piernas y calzado)
            combos_usados: combinaciones de torso/piernas (ver _clave_torso)
                que se intentan no repetir; si no hay otra, se repite

        Returns:
            Lista de prendas con scores ordenadas de mayor a menor
        """
        if not self.cargado:
            raise RuntimeError("El modelo recomendador no está cargado")

        tipo_a = prenda_base.get("tipo", "")
        color_a = prenda_base.get("color", "")
        momento_a = momento_de_prenda(prenda_base)

        # Convertir la matriz de compatibilidad a tuplas
        matriz = {
            tuple(k.split("|")): v
            for k, v in self.modelo_data.get("matriz_compat", {}).items()
        }

        # Compatibilidad de colores
        compat_col = {
            k: set(v)
            for k, v in self.modelo_data.get("compat_colores", {}).items()
        }

        scores = []
        for prenda in guardarropa:
            tipo_b = prenda.get("tipo", "")
            color_b = prenda.get("color", "")
            momento_b = momento_de_prenda(prenda)

            # Calcular score de co-ocurrencia
            par = tuple(sorted([tipo_a, tipo_b]))
            sc_cooc = matriz.get(par, 0.05)

            # Calcular score de compatibilidad de color
            colores_compat = compat_col.get(color_a, set())
            sc_color = 1.0 if color_b in colores_compat else 0.3

            # Calcular score de momento
            sc_momento = self._score_momento(momento_a, momento_b)

            # Score final ponderado
            score_final = (0.5 * sc_cooc) + (0.3 * sc_color) + (0.2 * sc_momento)

            scores.append({
                **prenda,
                "score": round(score_final, 4),
                "porcentaje": f"{round(score_final * 100, 1)}%",
                "detalle": {
                    "coocurrencia": round(sc_cooc, 4),
                    "color": round(sc_color, 4),
                    "momento": round(sc_momento, 4)
                }
            })

        scores.sort(key=lambda x: -x["score"])
        elegidas = self._elegir_por_espacio(prenda_base, scores, combos_usados)[:top_k]
        elegidas.sort(key=lambda x: -x["score"])
        return elegidas

    @staticmethod
    def _clave_torso(prendas: list) -> frozenset:
        """Identifica la combinación de superior, inferior o pieza única."""
        return frozenset(
            str(p.get("id", "")) for p in prendas
            if espacio_de(p.get("tipo")) in (SUPERIOR, INFERIOR, PIEZA_UNICA)
        )

    def _elegir_por_espacio(
        self,
        prenda_base: dict,
        candidatas: list,
        combos_usados: Optional[set] = None
    ) -> list:
        """
        Elige como mucho una candidata por espacio. `candidatas` viene ordenada
        por score descendente; el resultado, en orden de prioridad (torso y
        piernas, calzado, abrigo, accesorio).
        """
        espacio_base = espacio_de(prenda_base.get("tipo"))
        mejor = {}
        por_espacio = {}
        for prenda in candidatas:
            espacio = espacio_de(prenda.get("tipo"))
            mejor.setdefault(espacio, prenda)
            por_espacio.setdefault(espacio, []).append(prenda)

        dos_piezas = [SUPERIOR, INFERIOR]
        if espacio_base == PIEZA_UNICA:
            caminos = [[]]
        elif espacio_base in dos_piezas:
            caminos = [[e for e in dos_piezas if e != espacio_base]]
        else:
            # La base no viste el cuerpo: la mejor candidata define el camino
            primero = next(
                (e for e in mejor if e in (SUPERIOR, INFERIOR, PIEZA_UNICA)), None
            )
            caminos = [dos_piezas, [PIEZA_UNICA]]
            if primero == PIEZA_UNICA:
                caminos.reverse()

        # Formas completas de vestir el cuerpo, de la preferida a la menos: un
        # camino que no se puede completar no aporta ninguna
        opciones = []
        for camino in caminos:
            combinaciones = product(*(por_espacio.get(e, []) for e in camino))
            opciones += sorted(
                map(list, combinaciones), key=lambda o: -sum(p["score"] for p in o)
            )

        if opciones:
            cuerpo = opciones[0]
            if combos_usados:
                cuerpo = next(
                    (o for o in opciones
                     if self._clave_torso([prenda_base] + o) not in combos_usados),
                    cuerpo
                )
        else:
            cuerpo = [mejor[e] for e in caminos[0] if e in mejor]

        resto = [e for e in (CALZADO, ABRIGO, ACCESORIO) if e != espacio_base]
        return cuerpo + [mejor[e] for e in resto if e in mejor]

    def generar_outfit_diario(
        self,
        guardarropa: list,
        n_outfits: int = 3,
        disliked_ids: Optional[list] = None
    ) -> list:
        """
        Genera N outfits completos priorizando prendas menos usadas, sin
        repetir la combinación de superior e inferior (o la pieza única)
        mientras el armario dé para otra.

        Args:
            guardarropa: Lista de todas las prendas del usuario (ya filtradas
                por momento si aplica — este método no filtra por momento)
            n_outfits: Número de outfits a generar
            disliked_ids: IDs de prendas que el usuario no quiere

        Returns:
            Lista de outfits con prenda_base y complementos
        """
        if not guardarropa:
            return []

        # Filtrar prendas con dislike
        disliked = set(disliked_ids or [])
        prendas_disponibles = [p for p in guardarropa if str(p.get("id", "")) not in disliked]

        if not prendas_disponibles:
            prendas_disponibles = guardarropa

        # Ordenar por veces_usado (ascendente) — priorizar prendas menos usadas
        prendas_ordenadas = sorted(
            prendas_disponibles,
            key=lambda x: (x.get("veces_usado", 0), random.random())
        )

        # Base: nunca "desconocido"; primero las que visten el cuerpo, y
        # calzado, abrigo o accesorio solo si esas no alcanzan
        torso, otras = [], []
        for prenda in prendas_ordenadas:
            espacio = espacio_de(prenda.get("tipo"))
            if espacio in (SUPERIOR, INFERIOR, PIEZA_UNICA):
                torso.append(prenda)
            elif espacio != DESCONOCIDO:
                otras.append(prenda)

        outfits_generados = []
        prendas_base_usadas = set()
        combos_usados = set()

        # Con cada grupo de bases: primero sin repetir combinación de torso y,
        # si el armario no da para más, repitiendo
        for bases, permitir_repetir in (
            (torso, False), (torso, True), (otras, False), (otras, True)
        ):
            for prenda_candidata in bases:
                if len(outfits_generados) >= n_outfits:
                    break

                prenda_id = str(prenda_candidata.get("id", ""))
                if prenda_id in prendas_base_usadas:
                    continue

                complementos = self.recomendar(
                    prenda_candidata,
                    prendas_disponibles,
                    top_k=3,
                    combos_usados=combos_usados
                )
                if not complementos:  # Solo generar outfit si hay complementos
                    continue

                combo = self._clave_torso([prenda_candidata] + complementos)
                if combo in combos_usados and not permitir_repetir:
                    continue

                outfits_generados.append({
                    "prenda_base": prenda_candidata,
                    "complementos": complementos
                })
                prendas_base_usadas.add(prenda_id)
                if combo:
                    combos_usados.add(combo)

        return outfits_generados

    @property
    def n_pares(self) -> int:
        """Retorna el número de pares de compatibilidad en el modelo."""
        if self.modelo_data:
            return self.modelo_data.get("n_pares_reales", 0)
        return 0
