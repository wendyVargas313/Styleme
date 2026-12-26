# StyleMe - Middleware de autenticación JWT
import logging
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from jose import JWTError, jwt
from bson import ObjectId
from pymongo.errors import PyMongoError

from app.config.settings import settings
from app.config.database import get_db
from app.config.tiempo import ahora_utc

logger = logging.getLogger(__name__)

# Esquema de autenticación Bearer. Sin auto_error: respondería 403 cuando
# falta el token, y aquí todo problema de sesión es 401.
security = HTTPBearer(auto_error=False)


def crear_token(usuario_id: str, email: str) -> str:
    """
    Crea un JWT token para el usuario.
    
    Args:
        usuario_id: ID del usuario en MongoDB
        email: Email del usuario
    
    Returns:
        str: JWT token firmado
    """
    from datetime import timedelta

    payload = {
        "sub": usuario_id,
        "email": email,
        "exp": ahora_utc() + timedelta(days=settings.JWT_EXPIRE_DAYS),
        "iat": ahora_utc()
    }

    token = jwt.encode(
        payload,
        settings.JWT_SECRET_KEY,
        algorithm=settings.JWT_ALGORITHM
    )
    return token


def verificar_token(token: str) -> dict:
    """
    Verifica y decodifica un JWT token.
    
    Args:
        token: JWT token a verificar
    
    Returns:
        dict: Payload decodificado con usuario_id y email
    
    Raises:
        HTTPException: Si el token es inválido o expirado
    """
    try:
        payload = jwt.decode(
            token,
            settings.JWT_SECRET_KEY,
            algorithms=[settings.JWT_ALGORITHM]
        )
        usuario_id = payload.get("sub")
        email = payload.get("email")

        if not usuario_id or not email:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Token inválido: datos incompletos"
            )

        return {"usuario_id": usuario_id, "email": email}

    except JWTError as e:
        logger.warning(f"Token JWT inválido: {e}")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token inválido o expirado",
            headers={"WWW-Authenticate": "Bearer"}
        )


async def get_usuario_actual(
    credentials: HTTPAuthorizationCredentials | None = Depends(security),
    db=Depends(get_db)
) -> dict:
    """
    Dependencia FastAPI para obtener el usuario actual desde el JWT.
    Valida el token y verifica que el usuario existe en MongoDB.
    
    Returns:
        dict: Documento del usuario en MongoDB
    
    Raises:
        HTTPException 401: Si el token falta o es inválido, o si el usuario
            no existe o está inactivo
        HTTPException 503: Si la base de datos no responde
    """
    if credentials is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Falta el token de autenticación",
            headers={"WWW-Authenticate": "Bearer"}
        )

    # Verificar token JWT
    datos_token = verificar_token(credentials.credentials)
    usuario_id = datos_token["usuario_id"]

    try:
        # Buscar usuario en MongoDB
        usuario = await db.usuarios.find_one({
            "_id": ObjectId(usuario_id),
            "activo": True
        })

        if not usuario:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Usuario no encontrado o inactivo"
            )

        # Actualizar último acceso
        await db.usuarios.update_one(
            {"_id": ObjectId(usuario_id)},
            {"$set": {"ultimo_acceso": ahora_utc()}}
        )

        return usuario

    except HTTPException:
        raise
    except PyMongoError as e:
        # No es un problema del token: un 401 aquí cerraría la sesión en la app
        logger.error(f"Base de datos no disponible al autenticar: {type(e).__name__}")
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Servicio no disponible. Intenta de nuevo en unos minutos."
        )
    except Exception as e:
        logger.error(f"Error obteniendo usuario actual: {e}")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Error de autenticación"
        )
