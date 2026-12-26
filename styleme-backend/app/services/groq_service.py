# app/services/groq_service.py
"""Servicio de transporte hacia Groq: envía mensajes ya armados y devuelve la respuesta del modelo."""

import json
import logging
import time

from fastapi import HTTPException
from groq import (
    AsyncGroq,
    APIConnectionError,
    APIStatusError,
    APITimeoutError,
    AuthenticationError,
    BadRequestError,
    GroqError,
    NotFoundError,
    PermissionDeniedError,
    RateLimitError,
)

from app.config.settings import settings

logger = logging.getLogger(__name__)

_client: AsyncGroq | None = None

_IA_NO_DISPONIBLE = "El servicio de IA no está disponible en este momento. Intenta más tarde."
_IA_RESPUESTA_INVALIDA = "El servicio de IA devolvió una respuesta inválida. Intenta de nuevo."


def _fallo(modelo: str, error: str, status_code: int, detail: str, http="-") -> HTTPException:
    """
    Registra el fallo (proveedor, tipo de error y código HTTP) y arma la
    HTTPException con un mensaje genérico. El texto de las excepciones del SDK
    no se usa: trae el cuerpo de la respuesta de Groq.
    """
    logger.warning(f"IA: proveedor=Groq modelo={modelo} error={error} http={http}")
    return HTTPException(status_code=status_code, detail=detail)


class _ModeloNoDisponible(Exception):
    """Groq respondió que el modelo no existe o fue retirado (404/model_decommissioned)."""

    def __init__(self, causa: GroqError):
        self.causa = causa


def _get_client() -> AsyncGroq:
    """Instancia y cachea el cliente AsyncGroq de forma perezosa (no al importar el módulo)."""
    global _client
    if _client is not None:
        return _client

    if not settings.GROQ_API_KEY:
        raise _fallo("-", "falta configurar GROQ_API_KEY", 500, _IA_NO_DISPONIBLE)
    if not settings.GROQ_MODEL:
        raise _fallo("-", "falta configurar GROQ_MODEL", 500, _IA_NO_DISPONIBLE)

    # max_retries=0: este endpoint es sincrono con el usuario esperando; el
    # reintento automatico del SDK espera el retry-after dentro de la misma
    # llamada, lo que produjo latencias medidas de 24 s. Se prefiere fallar
    # rapido y propagar el 429 con su retry-after para que el cliente decida.
    _client = AsyncGroq(api_key=settings.GROQ_API_KEY, timeout=15.0, max_retries=0)
    return _client


def _reasoning_effort_para(modelo: str) -> str | None:
    """
    Nivel de razonamiento según la familia del modelo (Groq exige valores
    distintos por familia, ver console.groq.com/docs/reasoning):
    - openai/gpt-oss-*: el configurado en GROQ_REASONING_EFFORT (esta familia
      solo admite "low"/"medium"/"high", no "none").
    - qwen/*: "none" — sin razonamiento, para que message.content sea
      directamente el JSON esperado por json_mode.
    - cualquier otro modelo: no se envía el parámetro (no lo soporta).
    """
    if modelo.startswith("openai/gpt-oss"):
        return settings.GROQ_REASONING_EFFORT
    if modelo.startswith("qwen/"):
        return "none"
    return None


def _codigo_error_groq(e: GroqError) -> str | None:
    """Código de error del cuerpo de la respuesta de Groq (p. ej. "model_decommissioned"), si lo hay."""
    body = getattr(e, "body", None)
    if isinstance(body, dict):
        error = body.get("error")
        if isinstance(error, dict):
            codigo = error.get("code")
            if isinstance(codigo, str):
                return codigo
    return None


async def _intentar(
    client: AsyncGroq,
    modelo: str,
    mensajes: list[dict],
    json_mode: bool,
    temperatura: float,
    max_tokens: int,
) -> dict:
    """Un intento de chat completion contra `modelo`. Lanza _ModeloNoDisponible
    si Groq responde que el modelo no existe o fue retirado (para que el
    llamador decida si reintenta con el respaldo)."""
    kwargs: dict = {
        "model": modelo,
        "messages": mensajes,
        "temperature": temperatura,
        # Groq deprecó `max_tokens` en favor de `max_completion_tokens`.
        "max_completion_tokens": max_tokens,
    }

    reasoning_effort = _reasoning_effort_para(modelo)
    if reasoning_effort is not None:
        kwargs["reasoning_effort"] = reasoning_effort

    if json_mode:
        kwargs["response_format"] = {"type": "json_object"}

    inicio = time.perf_counter()
    try:
        respuesta = await client.chat.completions.create(**kwargs)
    # El orden de estos except es crítico: en groq==1.6.0 las excepciones son
    # jerárquicas (APITimeoutError hereda de APIConnectionError; todas las de
    # status heredan de APIStatusError -> APIError -> GroqError). Las ramas
    # específicas deben ir antes que las generales o quedarían inalcanzables.
    except NotFoundError as e:
        raise _ModeloNoDisponible(e) from e
    except RateLimitError as e:
        retry_after = None
        try:
            retry_after = e.response.headers.get("retry-after")
        except Exception:
            pass
        detail = "Se alcanzó el límite de peticiones al servicio de IA"
        if retry_after:
            detail += f" (retry-after: {retry_after})"
        raise _fallo(modelo, type(e).__name__, 429, detail, e.status_code) from None
    except (AuthenticationError, PermissionDeniedError) as e:
        raise _fallo(modelo, type(e).__name__, 500, _IA_NO_DISPONIBLE, e.status_code) from None
    except BadRequestError as e:
        # Algunos modelos retirados responden 400 con code="model_decommissioned"
        # en vez de 404 — se trata igual que NotFoundError (reintentable).
        if _codigo_error_groq(e) == "model_decommissioned":
            raise _ModeloNoDisponible(e) from e
        raise _fallo(modelo, type(e).__name__, 502, _IA_NO_DISPONIBLE, e.status_code) from None
    except APITimeoutError as e:
        raise _fallo(
            modelo, type(e).__name__, 504,
            "El servicio de IA tardó demasiado en responder. Intenta de nuevo.",
        ) from None
    except APIConnectionError as e:
        raise _fallo(
            modelo, type(e).__name__, 503,
            "No se pudo conectar con el servicio de IA. Intenta más tarde.",
        ) from None
    except APIStatusError as e:
        raise _fallo(modelo, type(e).__name__, 502, _IA_NO_DISPONIBLE, e.status_code) from None
    except GroqError as e:
        raise _fallo(modelo, type(e).__name__, 500, _IA_NO_DISPONIBLE) from None

    latencia_ms = round((time.perf_counter() - inicio) * 1000, 2)

    # Si el cuerpo no es JSON, el SDK devuelve el texto crudo (sin .choices)
    if not getattr(respuesta, "choices", None):
        raise _fallo(modelo, "respuesta sin choices", 502, _IA_RESPUESTA_INVALIDA, 200)

    eleccion = respuesta.choices[0]
    # Se toma solo message.content: el campo message.reasoning (razonamiento
    # de modelos como gpt-oss/qwen) se ignora deliberadamente, nunca es parte
    # de la respuesta que se usa.
    contenido = eleccion.message.content
    finish_reason = eleccion.finish_reason

    if not contenido or not contenido.strip():
        # Vacío es un error claro y distinto de "JSON inválido": típicamente
        # significa que el presupuesto de tokens se agotó en razonamiento
        # antes de emitir la respuesta.
        raise _fallo(modelo, "message.content vacío", 502, _IA_RESPUESTA_INVALIDA, 200)

    if json_mode and finish_reason == "length":
        raise _fallo(modelo, "JSON truncado por agotar max_tokens", 502, _IA_RESPUESTA_INVALIDA, 200)

    contenido_json = None
    if json_mode:
        try:
            contenido_json = json.loads(contenido)
        except json.JSONDecodeError as e:
            raise _fallo(modelo, type(e).__name__, 502, _IA_RESPUESTA_INVALIDA, 200) from None

    tokens_prompt = respuesta.usage.prompt_tokens if respuesta.usage is not None else 0
    tokens_respuesta = respuesta.usage.completion_tokens if respuesta.usage is not None else 0

    return {
        "contenido": contenido,
        "contenido_json": contenido_json,
        "modelo": respuesta.model,
        "tokens_prompt": tokens_prompt,
        "tokens_respuesta": tokens_respuesta,
        "finish_reason": finish_reason,
        "latencia_ms": latencia_ms,
    }


async def completar(
    mensajes: list[dict],
    *,
    json_mode: bool = False,
    temperatura: float = 0.7,
    max_tokens: int = 2048,
) -> dict:
    """
    Envía `mensajes` (formato chat de Groq/OpenAI) al modelo configurado y
    devuelve su respuesta. Si el modelo (GROQ_MODEL) fue retirado de Groq
    (404 o 400 con code="model_decommissioned"), reintenta una única vez con
    GROQ_MODEL_FALLBACK antes de fallar.

    Entrada:
        mensajes: lista no vacía de dicts con roles/contenido de chat.
        json_mode: si True, exige respuesta JSON válida (requiere que la
            palabra "json" aparezca en algún mensaje; lo exige la API de Groq).
        temperatura: temperatura de muestreo.
        max_tokens: tope de tokens de la respuesta (incluye los tokens de
            razonamiento de modelos como gpt-oss/qwen, que se generan antes
            del contenido final).

    Salida (dict):
        contenido: texto crudo de la respuesta.
        contenido_json: dict parseado si json_mode=True, si no None.
        modelo: modelo que efectivamente respondió (puede ser el de respaldo).
        tokens_prompt: tokens consumidos por el prompt.
        tokens_respuesta: tokens generados en la respuesta.
        finish_reason: motivo de finalización reportado por la API.
        latencia_ms: duración de la llamada en milisegundos.
    """
    if not isinstance(mensajes, list) or not mensajes:
        raise HTTPException(status_code=500, detail="'mensajes' debe ser una lista no vacía")

    if json_mode:
        # Groq rechaza el modo JSON con 400 si la palabra "json" no aparece
        # literalmente en el contenido de algún mensaje. Se valida localmente
        # para dar un error claro en vez de un 400 remoto confuso.
        contiene_json = any("json" in str(m.get("content", "")).lower() for m in mensajes)
        if not contiene_json:
            raise HTTPException(
                status_code=500,
                detail="json_mode=True requiere que la palabra 'json' aparezca en el contenido de algún mensaje",
            )

    client = _get_client()

    try:
        return await _intentar(client, settings.GROQ_MODEL, mensajes, json_mode, temperatura, max_tokens)
    except _ModeloNoDisponible as e:
        logger.warning(
            f"Groq: el modelo configurado '{settings.GROQ_MODEL}' no está disponible "
            f"({e.causa.__class__.__name__}); reintentando una vez con "
            f"el respaldo '{settings.GROQ_MODEL_FALLBACK}'"
        )
        try:
            return await _intentar(
                client, settings.GROQ_MODEL_FALLBACK, mensajes, json_mode, temperatura, max_tokens
            )
        except _ModeloNoDisponible as e2:
            # Es posible que ambos modelos hayan sido retirados: revisar
            # GROQ_MODEL/GROQ_MODEL_FALLBACK
            raise _fallo(
                f"{settings.GROQ_MODEL} y {settings.GROQ_MODEL_FALLBACK}",
                type(e2.causa).__name__, 500, _IA_NO_DISPONIBLE,
                getattr(e2.causa, "status_code", "-"),
            ) from None
