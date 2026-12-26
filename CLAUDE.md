# CLAUDE.md

Este archivo proporciona orientación a Claude Code (claude.ai/code) al trabajar con código en este repositorio.

## Descripción General del Proyecto

**StyleMe** es un sistema inteligente de recomendación de outfits para una aplicación móvil (Flutter), desarrollado como proyecto de tesis en la Universidad Manuela Beltrán. El sistema utiliza tres modelos de ML preentrenados (detección YOLO, clasificación de color KMeans y motor de recomendación basado en coocurrencia) para ayudar a los usuarios a crear outfits desde su guardarropa digitalizado.

**Stack tecnológico:**
- Backend: FastAPI + MongoDB + 3 modelos de ML (preentrenados, en la raíz del proyecto)
- Frontend: Flutter con gestión de estado Provider
- Autenticación: JWT (vencimiento a 7 días) + cifrado de contraseñas con bcrypt
- Pipeline ML: YOLO → recorte → KMeans → almacenamiento MongoDB → recomendación

---

## Comandos Esenciales

<!-- AUTO:COMANDOS:START -->
### Levantar el proyecto (Docker — vía recomendada)

Servicios definidos en `docker-compose.yml`: `mongo` (imagen `mongo:8.0`, volumen `mongo-data`) y `backend` (build desde `styleme-backend/Dockerfile`, volumen `u2net-cache` para rembg). El backend y MongoDB corren en Docker. No requiere instalar Python ni MongoDB.

```bash
docker compose build      # primera vez, o tras cambiar main.py, requirements.txt, Dockerfile o modelos
docker compose up -d      # levanta backend + mongo
docker compose stop       # apagar (NUNCA "down -v": borra la base de datos)
```

API en `http://localhost:8000` · Health: `GET /api/v1/health` · Docs: `/docs`
MongoDB del contenedor expuesta en `localhost:27018` (mapeada al `27017` interno), solo desde este equipo (`127.0.0.1`).
Zona horaria del backend: `America/Bogota` (`date.today()` y logs). Lo que se guarda en MongoDB va en UTC sin zona, siempre con `ahora_utc()` (`app/config/tiempo.py`).

**Qué se recarga solo:** `styleme-backend/app/` está montado y uvicorn corre con `--reload`. `main.py`, `requirements.txt`, el `Dockerfile` y los modelos van dentro de la imagen: exigen `docker compose build backend` y `docker compose up -d`. Cambios en `docker-compose.yml` o `.env`: solo `docker compose up -d`.

Los comandos manuales de abajo son la **alternativa sin Docker**.

### Configuración e Instalación del Backend (alternativa sin Docker)

```bash
# Instalar dependencias (Python 3.11+)
cd styleme-backend
pip install -r requirements.txt

# Iniciar el servidor (modo auto-recarga)
python main.py
# O: uvicorn main:app --reload --host 0.0.0.0 --port 8000

# Verificación de salud
curl http://localhost:8000/api/v1/health

# Documentación de API
# Navegador: http://localhost:8000/docs
```

**Requisitos (solo si no usas Docker):** MongoDB ejecutándose en `localhost:27017` (o configurado en `.env`)
<!-- AUTO:COMANDOS:END -->

### Configuración e Instalación del Frontend

```bash
cd styleme-flutter
flutter pub get

# Ejecutar en dispositivo/emulador conectado
flutter run

# Especificar dispositivo
flutter devices
flutter run -d <device_id>
```

**Configuración:** Actualizar `lib/config/api_config.dart` con la URL del backend:
- Emulador Android: `http://10.0.2.2:8000`
- Simulador iOS/web: `http://localhost:8000`
- Dispositivo físico: `http://192.168.1.X:8000`

---

## Arquitectura

### Backend (FastAPI)

**Estructura basada en MVC** en `styleme-backend/app/`:

| Capa | Propósito | Archivos |
|-----|----------|---------|
| **Views (Routers)** | Endpoints de FastAPI; maneja HTTP | `views/*_router.py` |
| **Controllers** | Lógica de negocio; llama servicios/ML | `controllers/*_controller.py` |
| **Models** | Esquemas de documentos MongoDB | `models/*_model.py` |
| **Schemas** | Validación Pydantic (solicitud/respuesta) | `schemas/*_schema.py` |
| **ML Agent** | Singleton que orquesta 3 modelos | `ml/ml_agent.py` |
| **Config** | Base de datos, configuración, entorno | `config/*.py` |
| **Middleware** | CORS, autenticación JWT | `middleware/*.py` |

**Punto de entrada clave:** `main.py` utiliza el gestor de contexto `lifespan` de FastAPI para:
1. Cargar 3 modelos de ML una sola vez al iniciar (patrón singleton — nunca recargar por solicitud)
2. Conectar a MongoDB
3. Registrar 7 routers (auth, guardarropa, recomendación, historial, invitado, tryon, agente)

### Pipeline de ML

Tres modelos trabajan en secuencia (`ml/ml_agent.py` → `ml_agent.procesar_imagen()`):

1. **Detección YOLO** (`styleme_detector.pt`, 20 clases de prendas)
   - Detecta tipo de prenda + caja delimitadora + confianza
   - Archivo: `ml/detector.py`

2. **Clasificación de Color KMeans** (`modelo_color.pkl`, 13 clases de color)
   - Clasifica el color dominante de la prenda detectada
   - Usa la prenda sin fondo (ML Kit del celular o rembg); si no hay, la región recortada de la caja delimitadora
   - Archivo: `ml/color_classifier.py`

3. **Recomendador por Coocurrencia** (`modelo_recomendador_outfits.pkl`)
   - Califica compatibilidad de outfits: `puntuación = 0.5×coocurrencia + 0.3×color + 0.2×momento`
   - Archivo: `ml/recommender.py`

Todos los archivos de modelos están en la **raíz del proyecto** (un nivel arriba de `styleme-backend/`), configurado mediante `ML_MODELS_PATH` en settings.

Además, `rembg` + `onnxruntime` (modelo u2net) se usan para quitar el fondo al agregar una prenda, cuando el celular no envía su recorte; en Docker el modelo u2net se cachea en el volumen `u2net-cache`.

### Frontend (Flutter)

**Gestión de estado basada en Provider:**
- `lib/app/` — Configuración de la app, rutas, tema
- `lib/controllers/` — Clases Provider (gestores de estado)
- `lib/views/` — Pantallas (autenticación, guardarropa, recomendaciones, historial)
- `lib/services/` — Cliente HTTP (DIO), selección de imágenes, almacenamiento local
- `lib/widgets/` — Componentes de UI reutilizables
- `lib/models/` — Modelos de datos Dart (coinciden con esquemas del backend)

**Servicios clave:**
- `services/api_service.dart` — Cliente DIO con inyección de token JWT y cierre de sesión ante un 401
- `services/image_service.dart` — Selector de imágenes + integración de cámara
- `services/storage_service.dart` — SharedPreferences para token JWT + datos de usuario

---

## Modelo de Datos (Colecciones de MongoDB)

| Colección | Propósito | Campos Clave |
|----------|----------|-------------|
| `usuarios` | Cuentas de usuario | `_id`, `email`, `nombre`, `password_hash`, `genero`, `activo`, `creado_en` |
| `prendas` | Artículos del guardarropa (ropa) | `_id`, `usuario_id`, `tipo`, `color`, `momento` (temporada: campo legado, se conserva como respaldo), `imagen_url`, `confianza_yolo`, `activa` |
| `outfits` | Outfits generados; también es el historial y guarda la retroalimentación | `_id`, `usuario_id`, `prenda_base_id`, `complementos[]`, `feedback`, `momento`, `tipo_generacion`, `generado_en` |
| `recomendaciones_evento` | Recomendaciones del agente de eventos | `_id`, `usuario_id`, `descripcion_evento`, `lugar`, `fecha`, `clima`, `outfits[]`, `creado_en` |
| `invitados` | Usos de la prueba gratuita | `_id`, `device_id`, `usado_en`, `expira_en`, `n_prendas` |

**Flujo:** El usuario sube imagen → YOLO detecta tipo de prenda → KMeans clasifica color → se almacena en `prendas` → el recomendador crea outfits desde `prendas` del usuario

---

<!-- AUTO:ENDPOINTS:START -->
## Estructura de API

Todos los endpoints bajo `/api/v1/` salvo el indicado como raíz. Columna "Auth" (✅ requiere `Authorization: Bearer <token>` vía `Depends(get_usuario_actual)`, ❌ pública):

| Router | Endpoint | Auth |
|---|---|---|
| `auth_router` (`/auth`) | `POST /auth/registro` | ❌ |
| | `POST /auth/login` | ❌ |
| | `GET /auth/perfil` | ✅ |
| | `GET /auth/perfil/totales` — prendas, outfits y guardados sin filtros | ✅ |
| | `POST /auth/foto-perfil` (foto para Try-On) | ✅ |
| | `GET /auth/foto-perfil` | ✅ |
| | `POST /auth/foto-avatar` | ✅ |
| | `GET /auth/foto-avatar` | ✅ |
| `guardarropa_router` (`/guardarropa`) | `POST /guardarropa/agregar` (YOLO+KMeans) | ✅ |
| | `GET /guardarropa/listar` | ✅ |
| | `GET /guardarropa/stats` | ✅ |
| | `PATCH /guardarropa/{prenda_id}` — corrige tipo, color o momento | ✅ |
| | `DELETE /guardarropa/{prenda_id}` (borrado lógico: `activa=False`) | ✅ |
| `recomendacion_router` (`/recomendar`) | `POST /recomendar/outfit` | ✅ |
| | `GET /recomendar/diario` | ✅ |
| | `POST /recomendar/outfits-ia` — `estado`: `ok`, `sin_prendas` o `ia_no_disponible` | ✅ |
| `historial_router` (`/historial`) | `GET /historial` | ✅ |
| | `POST /historial/feedback` | ✅ |
| | `DELETE /historial/{outfit_id}` | ✅ |
| `agente_router` (`/agente`, Groq) | `POST /agente/recomendar-evento` | ✅ |
| | `GET /agente/recomendaciones` | ✅ |
| | `GET /agente/recomendaciones/{recomendacion_id}` | ✅ |
| | `POST /agente/recomendaciones/{recomendacion_id}/outfits/{indice}/guardar` | ✅ |
| | `DELETE /agente/recomendaciones/{recomendacion_id}/outfits/{indice}` | ✅ |
| `invitado_router` (`/invitado`) | `POST /invitado/probar` | ❌ |
| `tryon_router` (`/tryon`, CatVTON) | `POST /tryon` | ✅ |
| | `GET /tryon/health` | ❌ |
| Sistema (`main.py`, sin router) | `GET /api/v1/health` — estado del `ml_agent` y conexión a MongoDB | ❌ |
| | `GET /` — info raíz de la API | ❌ |

Nota: `virtual_tryon_controller.py` define su propio `APIRouter(prefix="/virtual-tryon")` con `POST /generar` y `GET /health`, pero ese router nunca se monta en `main.py` — solo se reutilizan sus funciones desde `tryon_router.py`. Esas rutas `/virtual-tryon/*` no son accesibles por HTTP.

**Autenticación:** Agregar encabezado `Authorization: Bearer <token>`. Los tokens vencen en 7 días. Renovar mediante re-login. Token ausente, vencido o inválido, y usuario borrado o inactivo: 401 (la app cierra la sesión). Base de datos caída: 503.
<!-- AUTO:ENDPOINTS:END -->

---

## Patrones Importantes y Restricciones

### Carga de Modelos de ML
- **Crítico:** Los modelos se cargan **una sola vez al iniciar** mediante el gestor de contexto `lifespan` en `main.py`
- El `ml_agent` es un **Singleton** — nunca recargar modelos por solicitud (impacto severo en rendimiento)
- Verificar estado del modelo mediante `GET /api/v1/health` — incluye `yolo_loaded`, `color_loaded`, `rec_loaded`
- Si un modelo falla al cargar, todo el servidor falla al iniciar (intencional — detectar temprano)

### Procesamiento de Imágenes
- Solo JPG/PNG permitidos; máximo 5MB (`MAX_IMAGE_SIZE_BYTES` en settings)
- Umbral de confianza YOLO: 0.25 (codificado en `ml_agent.procesar_imagen()`)
- El color se clasifica sobre la prenda sin fondo; la caja delimitadora es el respaldo
- Las imágenes subidas se almacenan en `./uploads/` y se sirven estáticamente en `/uploads/<usuario_id>/<nombre_archivo>`

### Base de Datos y Transacciones
- MongoDB es asincrónico (librería motor) — todas las llamadas a BD deben ser `await`
- Sin soporte explícito de transacciones; confiar en operaciones atómicas de MongoDB
- Conexión a BD establecida al iniciar, cerrada al detener

### Seguridad
- Secreto JWT en `.env` (predeterminado a valor de demostración; cambiar en producción)
- Contraseñas cifradas con bcrypt (12 rondas)
- CORS configurado para permitir solicitudes de la app Flutter
- Validación de imágenes: tamaño, tipo MIME, extensión de archivo
- Aislamiento de usuario: cada usuario solo puede ver sus propias prendas/outfits

---

## Configuración del Entorno

> En Docker, el compose sobrescribe `MONGODB_URL` (`mongodb://mongo:27017`), `ML_MODELS_PATH` (`/app/models`) y `UPLOADS_PATH` (`/app/uploads`). Los valores del `.env` de abajo solo aplican en instalación manual (sin Docker).

Crear `.env` en `styleme-backend/` (o usar `.env.example`):

```env
# MongoDB
MONGODB_URL=mongodb://localhost:27017
MONGODB_DB_NAME=styleme_db

# JWT
JWT_SECRET_KEY=tu_clave_secreta_aqui
JWT_ALGORITHM=HS256
JWT_EXPIRE_DAYS=7

# Ruta de modelos ML (relativa a styleme-backend/)
ML_MODELS_PATH=../  # Apunta a la raíz del proyecto donde están los archivos .pt y .pkl

# Carga de imágenes
UPLOADS_PATH=./uploads
MAX_IMAGE_SIZE_MB=5

# API
API_VERSION=v1
```

---

## Tareas Comunes de Desarrollo

### Agregar un Nuevo Tipo de Prenda
1. El modelo YOLO ya está entrenado con 20 clases — verificar nombres de clases en endpoint `health`
2. Nuevos tipos requieren re-entrenar YOLO (fuera de este repositorio)
3. El clasificador de color se adapta automáticamente (paleta de 13 colores)

### Agregar un Nuevo Algoritmo de Recomendación
1. Modificar `recommender.py` — la función de puntuación está en el método `recomendar()`
2. Actual: `puntuación = 0.5×coocurrencia + 0.3×color + 0.2×momento`
3. Re-entrenar requiere retroalimentación histórica de outfits (ya recolectada en el campo `feedback` de `outfits`)

### Pruebas con curl
```bash
# Registrar
curl -X POST http://localhost:8000/api/v1/auth/registro \
  -H "Content-Type: application/json" \
  -d '{"nombre":"Prueba","email":"prueba@ejemplo.com","password":"Test1234!","genero":"femenino"}'

# Iniciar sesión (obtener token)
TOKEN=$(curl -s -X POST http://localhost:8000/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"email":"prueba@ejemplo.com","password":"Test1234!"}' | jq -r '.token')

# Agregar prenda (con archivo de imagen)
curl -X POST http://localhost:8000/api/v1/guardarropa/agregar \
  -H "Authorization: Bearer $TOKEN" \
  -F "imagen=@ruta/a/imagen.jpg" \
  -F "momento=noche"
```

---

## Problemas Comunes y Soluciones

1. **Los modelos no se cargan** → Verificar que `ML_MODELS_PATH` en `.env` apunte a la raíz del proyecto (no a `styleme-backend/`)
2. **MongoDB no se ejecuta** → El servidor arranca con una advertencia, pero todo lo que use la base falla; `health` muestra `"database": "disconnected"`
3. **Falla la carga de imagen** → Validar tamaño de archivo (<5MB), tipo MIME (JPG/PNG) y permisos de directorio
4. **Flutter no puede alcanzar el backend** → Verificar que la URL en `api_config.dart` coincida con tu configuración de red
5. **Token JWT expirado** → Los usuarios deben re-iniciar sesión (actualmente no hay endpoint de renovación)
6. **Confianza de YOLO muy alta** → Si las prendas no se detectan, el umbral de confianza puede ser demasiado estricto (actualmente 0.25)

---

## Documentación de Referencia

- **Documentación de API:** `http://localhost:8000/docs` (Interfaz Swagger interactiva)
- **README.md:** Descripción general e instrucciones de instalación
- **Modelos de ML:** Entrenados en dataset Clothing-Detection-6 (Roboflow) — ver métricas en README
- **Compilación de Flutter:** Ver la sección "Frontend (Flutter)" de `README.md`
