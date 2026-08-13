# dbdiscrepanciasestrellas

Dashboard visual de **análisis de discrepancias** entre tres fuentes de datos del sistema *Estrellas Semáforo*:

- `diseno_estrellas.Tabla` (exportación XLSX del 06/08/2026)
- `diseno_estrellas.eventos_app` (en vivo, app/GHL)
- `diseno_estrellas.ventas` (en vivo, app/GHL)

El dashboard clasifica cada `external_id` en:

| Nivel      | Significado |
|------------|-------------|
| 🟢 OK      | Coincide correctamente |
| 🔵 INFO    | Discrepancia menor (formato, fecha post-exportación) |
| 🟡 WARNING | Dato faltante o requiere revisión |
| 🔴 CRITICAL| Discrepancia grave (estado previo a fecha de corte) |

Incluye la **corrección de query3** que elimina los 210 falsos positivos generados al comparar `COUNT(Tabla)` vs `SUM(payloadproductsquantity)` directamente, usando `productos_por_aparicion`.

---

## 📁 Estructura del repositorio

```
dbdiscrepanciasestrellas/
├── Dockerfile              # Imagen nginx:alpine que sirve el dashboard
├── nginx.conf              # Configuración (puerto 80, gzip JSON, cache)
├── .dockerignore
├── .gitignore
├── README.md
├── PLAN_ANALISIS_TABLAS.md # Documento del plan y la lógica
├── dashboard/              # ⬅️ Archivos servidos por nginx
│   ├── index.html
│   ├── all_records.json
│   ├── kpis.json
│   ├── semaforo.json
│   └── tipos.json
└── scripts/
    ├── analisis_comparacion.sql   # Crea y puebla diseno_estrellas.analisis_comparacion
    ├── dashboard_queries.sql      # Queries para KPIs / semáforo / detalle
    └── refresh_data.py            # Regenera los JSON desde PostgreSQL
```

---

## 🚀 Despliegue en EasyPanel

### Opción A — Imagen estática (más simple)

1. **Sube el repo a GitHub** (ver instrucciones abajo).
2. En **EasyPanel** → *Create Service* → *App*:
   - **Source**: GitHub → selecciona `dbdiscrepanciasestrellas`.
   - **Build method**: Dockerfile.
   - **Port**: `80`.
   - **Domain**: el que quieras (ej: `discrepancias.tudominio.com`).
3. EasyPanel compilará la imagen y expondrá el dashboard automáticamente.

> ⚠️ Los JSON vienen con el snapshot del 06/08/2026. Para refrescarlos, regenera localmente (ver `scripts/refresh_data.py`) y haz `git push`.

### Opción B — Con auto-refresco de datos

EasyPanel también permite definir **variables de entorno** y un **comando de inicio custom**:

```
DB_HOST=187.77.206.165
DB_PORT=5432
DB_NAME=estrellas_semaforo
DB_USER=postgres
DB_PASSWORD=<tu_password>
REFRESH_ON_BOOT=true
```

Y usar un `Dockerfile.refresh` (te lo genero si quieres) que al arrancar corra `refresh_data.py` antes de levantar nginx.

---

## 💻 Ejecución local (sin Docker)

```powershell
cd "D:\Proyectos\Nueva carpeta (2)\dbdiscrepanciasestrellas\dashboard"
python -m http.server 8080
```

Abrir en el navegador: <http://localhost:8080/>

---

## 🔄 Regenerar los JSON desde PostgreSQL

Requisitos: `psql` en el PATH y `python >= 3.10`.

```powershell
cd "D:\Proyectos\Nueva carpeta (2)\dbdiscrepanciasestrellas"
$env:DB_PASSWORD = "Spqiyhyj7ri77EF"
python scripts/refresh_data.py
```

Esto:

1. Reconstruye la tabla `diseno_estrellas.analisis_comparacion`.
2. Sobrescribe `all_records.json`, `kpis.json`, `semaforo.json`, `tipos.json`.

---

## 📊 Resultados del último análisis (06/08/2026)

| Métrica | Valor |
|---|---:|
| Total IDs únicos | **2,372** |
| Coinciden Total | **1,801** (75.9%) |
| Solo en Tabla | 406 (17.1%) |
| Solo en Eventos | 165 (7.0%) |
| Falsos positivos eliminados por query3 | 210 |
| CRITICAL | 0 |
| WARNING | 515 |
| INFO | 199 |
| OK | 1,658 |

---

## ⬆️ Subir a GitHub (dbdiscrepanciasestrellas)

```powershell
cd "D:\Proyectos\Nueva carpeta (2)\dbdiscrepanciasestrellas"
git init
git add .
git commit -m "feat: dashboard de discrepancias + Dockerfile para EasyPanel"
git branch -M main
git remote add origin https://github.com/<tu-usuario>/dbdiscrepanciasestrellas.git
git push -u origin main
```

> Si aún no tienes el repo creado, créalo primero desde <https://github.com/new> con el nombre `dbdiscrepanciasestrellas` (vacío, sin README ni .gitignore).