# StyleMe - Hora del servidor
from datetime import datetime, timezone


def ahora_utc() -> datetime:
    """
    Hora actual en UTC y sin zona horaria, como se guarda en MongoDB y como la
    devuelve Motor. No depende de TZ, que solo afecta a date.today() y a los
    logs.
    """
    return datetime.now(timezone.utc).replace(tzinfo=None)
