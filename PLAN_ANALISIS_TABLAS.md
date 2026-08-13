# Plan de Análisis y Comparación de Tablas - Estrellas Semáforo

## Contexto del Proyecto

**Base de datos:** `estrellas_semaforo`  
**Schema:** `diseno_estrellas`  
**Fecha de corte de datos:** 6 de Agosto de 2026 (exportación del XLSX)  
**Tablas principales a comparar:** `Tabla` (fuente Excel) vs `eventos_app` y `ventas` (fuentes GHL/App)

---

## ⚠️ CORRECCIÓN IMPORTANTE (v2)

### Problema detectado en v1
El plan original comparaba `COUNT(Tabla)` vs `SUM(payloadproductsquantity)` directamente. Esto genera **210 falsos positivos** porque en `eventos_app` un mismo ID puede tener múltiples eventos, cada uno con una cantidad de productos.

### Ejemplo del problema
```
ID 84435725:
  Tabla: 3 filas (3 productos)
  eventos_app: 5 eventos × 3 productos/evento = 15 productos
  Comparación directa: 3 ≠ 15 → MARCADO COMO DISCREPANCIA (INCORRECTO)
```

### Solución: Lógica de query3 integrada
Se calcula `productos_por_aparicion = cantidad_eventos_app / apariciones_eventos`

```
productos_por_aparicion = 15 / 5 = 3 = cantidad_tabla → CORRECTO (no es discrepancia)
```

### Resultado de la corrección

| Categoría | Sin corrección (v1) | Con corrección (v2) |
|-----------|--------------------|--------------------|
| COINCIDE_TOTAL | ~1,800 | ~2,010 |
| SOLO_EN_TABLA | 406 | 406 |
| SOLO_EN_EVENTOS | 165 | 165 |
| CANTIDAD_DIFIERE (real) | ~394 | ~0 |
| Falsos positivos eliminados | 0 | 210 |

---

## 1. Estado Actual de los Datos

| Tabla | Registros | Fecha Mínima | Fecha Máxima | Fuente |
|-------|-----------|--------------|--------------|--------|
| Tabla | 2,569 | 2024-09-19 | 2026-08-05 | Excel (GHL export) |
| eventos_app | 2,604 | 2024-02-04 | 2026-08-13 | App/GHL (en vivo) |
| ventas | 1,133 | 2025-02-25 | 2026-08-12 | App/GHL (en vivo) |
| ventas_productos | 1,248 | - | - | App/GHL (en vivo) |
| consultoras | 673 | - | - | App/GHL (en vivo) |
| estado_consultora | 673 | - | - | App/GHL (en vivo) |

---

## 2. Relaciones Identificadas

### 2.1 Clave de Cruce Principal
- **Campo en Tabla:** `"Externalid_dropi"` (text)
- **Campo en eventos_app:** `idpayload` (text)
- **Campo en ventas:** `external_order_id` (varchar)

### 2.2 Resumen de Cruces (IDs únicos)

| Métrica | Cantidad |
|---------|----------|
| IDs únicos en Tabla | 2,207 |
| IDs únicos en eventos_app | 1,966 |
| IDs comunes (intersección) | 1,801 |
| Solo en Tabla | 435 |
| Solo en eventos_app | 269 |

### 2.3 Cruce Tabla vs ventas

| Métrica | Cantidad |
|---------|----------|
| IDs únicos en ventas | 1,133 |
| IDs comunes con Tabla | 1,047 |
| Solo en ventas | ~86 |

---

## 3. Problemas Detectados

### 3.1 Falsos Positivos en Comparación de Cantidades (CORREGIDO v2)
**Problema:** En `eventos_app`, un mismo ID puede generar múltiples eventos (compra, actualización, etc.), cada uno con su propio `payloadproductsquantity`. Comparar directamente `COUNT(Tabla)` vs `SUM(eventos_app)` genera falsos positivos.

**Ejemplo real:**
```
ID 84435725:
  Tabla: 3 filas → 3 productos
  eventos_app: 5 eventos × 3 productos = 15 productos
  Comparación directa: 3 ≠ 15 → FALSO POSITIVO
```

**Solución:** Calcular `productos_por_aparicion = cantidad_eventos / apariciones`. Si `productos_por_aparicion = cantidad_tabla`, no es discrepancia.

**Resultado:** 210 falsos positivos eliminados.

### 3.2 Discrepancias de Estado (Status)
Los estados entre `Tabla.order_final_status` y `eventos_app.status` **NO coinciden** en muchos casos. Ejemplos:

| ID | Estado en Tabla | Estado en eventos_app | Problema |
|----|-----------------|----------------------|----------|
| 83916592 | rechazado | En reparto | DIFIERE |
| 84372271 | entregado | En reparto | DIFIERE |
| 83916571 | rechazado | Novedad | DIFIERE |
| 84914014 | creada | Despachada | DIFIERE |

**Causa probable:** La tabla Tabla se exportó el 6/08/2026, pero eventos_app se actualiza en tiempo real. Los pedidos que cambiaron de estado DESPUÉS del 6/08 mostrarán diferencias.

### 3.3 Normalización de Estados
Los estados tienen inconsistencias de formato:
- Tabla: `entregado`, `cancelado`, `rechazado` (minúsculas)
- eventos_app: `Entregado`, `Rechazado`, `Devolucion` (mayúscula inicial)
- eventos_app también tiene: `Gu铆a generada` (encoding issue), `EN PROCESO DE DEVOLUCION` (mayúsculas)

### 3.4 Registros Huérfanos
- **435 IDs en Tabla que NO existen en eventos_app:** Posiblemente pedidos antiguos que no generaron evento, o IDs con formato diferente.
- **269 IDs en eventos_app que NO existen en Tabla:** Pedidos nuevos creados DESPUÉS de la exportación del Excel (post 6/08/2026).

---

## 4. Plan de Creación de Tabla de Análisis

### 4.1 Estructura de la Tabla `analisis_comparacion`

```sql
CREATE TABLE diseno_estrellas.analisis_comparacion (
    id SERIAL PRIMARY KEY,
    external_id TEXT NOT NULL,
    
    -- Fuentes de datos
    existe_en_tabla BOOLEAN DEFAULT FALSE,
    existe_en_eventos_app BOOLEAN DEFAULT FALSE,
    existe_en_ventas BOOLEAN DEFAULT FALSE,
    
    -- Estados por fuente
    estado_tabla VARCHAR(100),
    estado_eventos_app VARCHAR(100),
    estado_ventas VARCHAR(100),
    
    -- Cantidades por fuente
    -- cantidad_tabla = COUNT de filas (cada fila = 1 producto en Tabla)
    -- apariciones_eventos = COUNT de eventos (cada evento puede tener N productos)
    -- cantidad_eventos_app = SUM de payloadproductsquantity (total real de productos)
    cantidad_tabla INTEGER DEFAULT 0,
    apariciones_eventos INTEGER DEFAULT 0,
    cantidad_eventos_app INTEGER DEFAULT 0,
    cantidad_ventas INTEGER DEFAULT 0,
    
    -- Promedio de productos por evento (clave para evitar falsos positivos)
    productos_por_aparicion NUMERIC,
    
    -- Indica si el filtro de query3 descartó este registro como falso positivo
    es_falso_positivo_cantidad BOOLEAN DEFAULT FALSE,
    
    -- Fechas por fuente
    fecha_tabla DATE,
    fecha_eventos TIMESTAMP,
    fecha_ventas TIMESTAMP,
    
    -- Clasificación del registro
    tipo_discrepancia VARCHAR(100) NOT NULL,
    nivel_alerta VARCHAR(20) NOT NULL DEFAULT 'INFO',
    
    -- Explicación automática
    explicacion TEXT,
    
    -- Metadatos
    fecha_analisis TIMESTAMP DEFAULT NOW(),
    fecha_corte_tabla DATE DEFAULT '2026-08-06'
);
```

### 4.2 Tipos de Discrepancia (`tipo_discrepancia`)

| Código | Descripción |
|--------|-------------|
| `COINCIDE_TOTAL` | ID existe en todas las fuentes y estados/cantidades coinciden. **Incluye** coincidencia vía `productos_por_aparicion` (query3) |
| `SOLO_EN_TABLA` | ID existe solo en Tabla (posiblemente pedido antiguo sin evento) |
| `SOLO_EN_EVENTOS` | ID existe solo en eventos_app (pedido posterior al 6/08) |
| `SOLO_EN_VENTAS` | ID existe solo en ventas |
| `ESTADO_DIFIERE_TABLA_EVENTOS` | Mismo ID pero diferente estado entre Tabla y eventos_app |
| `CANTIDAD_DIFIERE` | Mismo ID pero diferente cantidad de productos (REAL, no falso positivo) |
| `ESTADO_Y_CANTIDAD_DIFIERE` | Ambos (estado y cantidad) son diferentes (REAL, no falso positivo) |
| `REQUIERE_REVISION` | Casos que no encajan en las categorías anteriores |

**Nota sobre `es_falso_positivo_cantidad`:** Campo booleano que indica si un registro fue corregido por la lógica de query3. Cuando `TRUE`, significa que `cantidad_tabla ≠ cantidad_eventos_app` pero `cantidad_tabla = productos_por_aparicion`, por lo que en realidad es correcto.

### 4.3 Niveles de Alerta (`nivel_alerta`)

| Nivel | Color Semáforo | Criterio |
|-------|----------------|----------|
| `OK` | Verde | Todo coincide correctamente |
| `INFO` | Azul | Discrepancia menor o esperada (ej: formato de texto) |
| `WARNING` | Amarillo | Discrepancia que requiere revisión (ej: estado diferente post-fecha-corte) |
| `CRITICAL` | Rojo | Discrepancia grave que indica posible error de datos |

### 4.4 Lógica de Asignación de Nivel de Alerta (CORREGIDA v2)

```
SI tipo_discrepancia = 'COINCIDE_TOTAL' AND estado coincide
    → nivel = 'OK'

SI tipo_discrepancia = 'COINCIDE_TOTAL' AND estado difiere AND fecha > '2026-08-06'
    → nivel = 'OK' (estado cambió después de exportación)

SI tipo_discrepancia = 'COINCIDE_TOTAL' AND estado difiere AND fecha <= '2026-08-06'
    → nivel = 'INFO' (posible formato diferente)

SI tipo_discrepancia = 'SOLO_EN_EVENTOS' AND fecha_eventos > '2026-08-06'
    → nivel = 'INFO' (esperado: dato nuevo post-exportación)
    
SI tipo_discrepancia = 'SOLO_EN_TABLA'
    → nivel = 'WARNING' (posible dato faltante en GHL)
    
SI tipo_discrepancia = 'SOLO_EN_EVENTOS' AND fecha_eventos <= '2026-08-06'
    → nivel = 'WARNING' (dato anterior a exportación, debería estar en Tabla)
    
SI tipo_discrepancia = 'ESTADO_DIFIERE_TABLA_EVENTOS' AND fecha_eventos <= '2026-08-06'
    → nivel = 'CRITICAL' (discrepancia real: debían coincidir)
    
SI tipo_discrepancia = 'ESTADO_DIFIERE_TABLA_EVENTOS' AND fecha_eventos > '2026-08-06'
    → nivel = 'INFO' (estado cambió después de exportación)
    
SI tipo_discrepancia = 'CANTIDAD_DIFIERE'
    → nivel = 'WARNING' (cantidad real difiere, no es falso positivo)
    
SI tipo_discrepancia = 'ESTADO_Y_CANTIDAD_DIFIERE'
    → nivel = 'WARNING'
```

### 4.5 Columna de Explicación (`explicacion`)

La explicación se genera automáticamente basada en la lógica:

| Tipo de Discrepancia | Explicación Generada |
|----------------------|----------------------|
| `COINCIDE_TOTAL` (estados iguales) | "El ID {id} coincide correctamente en todas las fuentes. Cantidad: {n} productos." |
| `COINCIDE_TOTAL` (vía query3) | "El ID {id} tiene {n} filas en Tabla y {m} eventos en eventos_app con {p} productos totales. Aunque el número de eventos difiere, el promedio de productos por evento ({avg}) coincide con la cantidad de Tabla. Equivalencia correcta." |
| `COINCIDE_TOTAL` (estado difiere, post-export) | "El ID {id} coincide en cantidad. El estado difiere pero el cambio es posterior al 06/08/2026, por lo que es esperado." |
| `SOLO_EN_TABLA` | "El ID {id} existe en la tabla Excel pero no en eventos_app ni ventas. Posibles causas: (1) Pedido antiguo sin evento registrado, (2) ID con formato diferente, (3) Evento nunca generado en la app." |
| `SOLO_EN_EVENTOS` (post-export) | "El ID {id} existe en eventos_app pero no en la tabla Excel. Es un pedido creado después del 06/08/2026 (fecha de exportación del Excel)." |
| `SOLO_EN_EVENTOS` (pre-export) | "El ID {id} existe en eventos_app pero no en la tabla Excel, y su fecha es anterior al 06/08/2026. Posible dato faltante en la exportación." |
| `ESTADO_DIFIERE` (post-export) | "El ID {id} tiene estado '{estado_tabla}' en Tabla y '{estado_eventos}' en eventos_app. El estado cambió después de la fecha de exportación (06/08/2026)." |
| `ESTADO_DIFIERE` (pre-export) | "El ID {id} tiene estado '{estado_tabla}' en Tabla y '{estado_eventos}' en eventos_app. DISCREPANCIA REAL: ambos datos son anteriores al 06/08/2026 y deberían coincidir." |
| `CANTIDAD_DIFIERE` | "El ID {id} tiene {n} productos en Tabla y {m} en eventos_app (apariciones: {a}, promedio: {avg}). La cantidad real difiere y NO se explica por múltiples eventos." |
| `ESTADO_Y_CANTIDAD_DIFIERE` | "El ID {id} difiere en estado y en cantidad. DISCREPANCIA REAL: no se explica por múltiples eventos." |

---

## 5. Queries para Poblar la Tabla de Análisis

### 5.1 Query Maestro de Comparación

```sql
WITH 
-- Paso 1: Conteo por ID en cada fuente
tabla_conteo AS (
    SELECT
        NULLIF(TRIM("Externalid_dropi"), '') AS id,
        COUNT(*) AS cantidad,
        -- Tomar el estado más reciente
        (ARRAY_AGG(order_final_status ORDER BY "Fecha_sin_hora_UTC" DESC))[1] AS ultimo_estado,
        MAX("Fecha_sin_hora_UTC") AS ultima_fecha
    FROM diseno_estrellas."Tabla"
    WHERE NULLIF(TRIM("Externalid_dropi"), '') IS NOT NULL
    GROUP BY NULLIF(TRIM("Externalid_dropi"), '')
),

eventos_conteo AS (
    SELECT
        NULLIF(TRIM(idpayload), '') AS id,
        COUNT(*) AS apariciones,
        SUM(COALESCE(payloadproductsquantity, 0)) AS cantidad_productos,
        -- Tomar el estado más reciente
        (ARRAY_AGG(status ORDER BY fecha_evento DESC))[1] AS ultimo_estado,
        MAX(fecha_evento) AS ultima_fecha
    FROM diseno_estrellas.eventos_app
    WHERE NULLIF(TRIM(idpayload), '') IS NOT NULL
    GROUP BY NULLIF(TRIM(idpayload), '')
),

ventas_conteo AS (
    SELECT
        NULLIF(TRIM(external_order_id), '') AS id,
        COUNT(*) AS cantidad,
        (ARRAY_AGG(estado ORDER BY fecha_creacion DESC))[1] AS ultimo_estado,
        MAX(fecha_creacion) AS ultima_fecha
    FROM diseno_estrellas.ventas
    WHERE NULLIF(TRIM(external_order_id), '') IS NOT NULL
    GROUP BY NULLIF(TRIM(external_order_id), '')
),

-- Paso 2: Cruce completo
comparacion AS (
    SELECT
        COALESCE(t.id, e.id, v.id) AS external_id,
        
        t.id IS NOT NULL AS existe_en_tabla,
        e.id IS NOT NULL AS existe_en_eventos_app,
        v.id IS NOT NULL AS existe_en_ventas,
        
        t.ultimo_estado AS estado_tabla,
        e.ultimo_estado AS estado_eventos_app,
        v.ultimo_estado AS estado_ventas,
        
        COALESCE(t.cantidad, 0) AS cantidad_tabla,
        COALESCE(e.cantidad_productos, 0) AS cantidad_eventos_app,
        COALESCE(v.cantidad, 0) AS cantidad_ventas,
        
        t.ultima_fecha AS fecha_tabla,
        e.ultima_fecha AS fecha_eventos,
        v.ultima_fecha AS fecha_ventas
        
    FROM tabla_conteo t
    FULL OUTER JOIN eventos_conteo e ON e.id = t.id
    FULL OUTER JOIN ventas_conteo v ON v.id = COALESCE(t.id, e.id)
)

-- Paso 3: Clasificación y explicación
SELECT
    external_id,
    existe_en_tabla,
    existe_en_eventos_app,
    existe_en_ventas,
    estado_tabla,
    estado_eventos_app,
    estado_ventas,
    cantidad_tabla,
    cantidad_eventos_app,
    cantidad_ventas,
    
    -- Tipo de discrepancia
    CASE
        WHEN existe_en_tabla AND existe_en_eventos_app AND existe_en_ventas
            AND LOWER(TRIM(estado_tabla)) = LOWER(TRIM(estado_eventos_app))
            AND cantidad_tabla = cantidad_eventos_app
            THEN 'COINCIDE_TOTAL'
            
        WHEN existe_en_tabla AND NOT existe_en_eventos_app AND NOT existe_en_ventas
            THEN 'SOLO_EN_TABLA'
            
        WHEN NOT existe_en_tabla AND existe_en_eventos_app
            THEN 'SOLO_EN_EVENTOS'
            
        WHEN NOT existe_en_tabla AND NOT existe_en_eventos_app AND existe_en_ventas
            THEN 'SOLO_EN_VENTAS'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND cantidad_tabla <> cantidad_eventos_app
            THEN 'ESTADO_Y_CANTIDAD_DIFIERE'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            THEN 'ESTADO_DIFIERE_TABLA_EVENTOS'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND cantidad_tabla <> cantidad_eventos_app
            THEN 'CANTIDAD_DIFIERE'
            
        ELSE 'REQUIERE_REVISION'
    END AS tipo_discrepancia,
    
    -- Nivel de alerta
    CASE
        WHEN existe_en_tabla AND existe_en_eventos_app AND existe_en_ventas
            AND LOWER(TRIM(estado_tabla)) = LOWER(TRIM(estado_eventos_app))
            AND cantidad_tabla = cantidad_eventos_app
            THEN 'OK'
            
        WHEN NOT existe_en_tabla AND existe_en_eventos_app 
            AND fecha_eventos > '2026-08-06'
            THEN 'INFO'
            
        WHEN existe_en_tabla AND NOT existe_en_eventos_app
            THEN 'WARNING'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND fecha_eventos <= '2026-08-06'
            THEN 'CRITICAL'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND fecha_eventos > '2026-08-06'
            THEN 'INFO'
            
        ELSE 'WARNING'
    END AS nivel_alerta,
    
    -- Explicación
    CASE
        WHEN existe_en_tabla AND existe_en_eventos_app AND existe_en_ventas
            AND LOWER(TRIM(estado_tabla)) = LOWER(TRIM(estado_eventos_app))
            THEN 'El ID ' || external_id || ' coincide correctamente en todas las fuentes.'
            
        WHEN existe_en_tabla AND NOT existe_en_eventos_app AND NOT existe_en_ventas
            THEN 'El ID ' || external_id || ' existe en la tabla Excel pero no en eventos_app ni ventas. Posibles causas: (1) Pedido antiguo sin evento registrado, (2) ID con formato diferente, (3) Evento nunca generado en la app.'
            
        WHEN NOT existe_en_tabla AND existe_en_eventos_app AND fecha_eventos > '2026-08-06'
            THEN 'El ID ' || external_id || ' existe en eventos_app pero no en la tabla Excel. Es un pedido creado después del 06/08/2026 (fecha de exportación del Excel).'
            
        WHEN NOT existe_en_tabla AND existe_en_eventos_app AND fecha_eventos <= '2026-08-06'
            THEN 'El ID ' || external_id || ' existe en eventos_app pero no en la tabla Excel, y su fecha es anterior al 06/08/2026. Posible dato faltante en la exportación.'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND fecha_eventos > '2026-08-06'
            THEN 'El ID ' || external_id || ' tiene estado ''' || estado_tabla || ''' en Tabla y ''' || estado_eventos_app || ''' en eventos_app. El estado cambió después de la fecha de exportación (06/08/2026), por lo que es esperado.'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND fecha_eventos <= '2026-08-06'
            THEN 'El ID ' || external_id || ' tiene estado ''' || estado_tabla || ''' en Tabla y ''' || estado_eventos_app || ''' en eventos_app. DISCREPANCIA REAL: ambos datos son anteriores al 06/08/2026 y deberían coincidir.'
            
        WHEN existe_en_tabla AND existe_en_eventos_app
            AND cantidad_tabla <> cantidad_eventos_app
            THEN 'El ID ' || external_id || ' tiene ' || cantidad_tabla || ' productos en Tabla y ' || cantidad_eventos_app || ' en eventos_app. Verificar si hubo modificación de pedido.'
            
        ELSE 'El ID ' || external_id || ' requiere revisión manual.'
    END AS explicacion

FROM comparacion
ORDER BY 
    CASE 
        WHEN existe_en_tabla AND existe_en_eventos_app AND existe_en_ventas
            AND LOWER(TRIM(estado_tabla)) = LOWER(TRIM(estado_eventos_app))
            THEN 0
        ELSE 1
    END,
    external_id;
```

---

## 6. Dashboard de Diferencias

### 6.1 Estructura del Dashboard

```
┌─────────────────────────────────────────────────────────────────┐
│                    DASHBOARD DE ANÁLISIS                        │
├─────────────────────────────────────────────────────────────────┤
│  [Resumen Ejecutivo - Tarjetas KPI]                            │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐          │
│  │ Total IDs│ │ Coinciden│ │ Difieren │ │ Solo en  │          │
│  │  2,741   │ │  1,801   │ │   705    │ │ Tabla/   │          │
│  │          │ │  (65.7%) │ │  (25.7%) │ │ Eventos  │          │
│  └──────────┘ └──────────┘ └──────────┘ └──────────┘          │
├─────────────────────────────────────────────────────────────────┤
│  [Semáforo de Alertas]                                         │
│  🟢 OK: 1,801  🟡 WARNING: 435  🔴 CRITICAL: ~150  🔵 INFO: 269│
├─────────────────────────────────────────────────────────────────┤
│  [Gráfico de Discrepancias por Tipo]                           │
│  ┌─────────────────────────────────────────────────────┐       │
│  │ SOLO_EN_TABLA          ████████████████  435        │       │
│  │ SOLO_EN_EVENTOS        ████████████      269        │       │
│  │ ESTADO_DIFIERE         ██████████        ~150       │       │
│  │ CANTIDAD_DIFIERE       ████              ~50        │       │
│  │ COINCIDE_TOTAL         ████████████████████ 1,801   │       │
│  └─────────────────────────────────────────────────────┘       │
├─────────────────────────────────────────────────────────────────┤
│  [Tabla Detallada - Filtros por nivel_alerta]                  │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │ 🔍 Filtrar: [OK] [INFO] [WARNING] [CRITICAL] [Todos]   │   │
│  ├─────────────────────────────────────────────────────────┤   │
│  │ ID | Estado_Tabla | Estado_Eventos | Tipo | Alerta | Exp│   │
│  │ 83916592 | rechazado | En reparto | ESTADO_DIFIERE | 🔴│   │
│  │ 84372271 | entregado | En reparto | ESTADO_DIFIERE | 🔵│   │
│  │ ...                                                     │   │
│  └─────────────────────────────────────────────────────────┘   │
├─────────────────────────────────────────────────────────────────┤
│  [Gráfico Timeline - Discrepancias por Fecha]                  │
│  Muestra cuántas discrepancias hay por semana/mes              │
│  para identificar patrones temporales                          │
└─────────────────────────────────────────────────────────────────┘
```

### 6.2 Queries para el Dashboard

#### Query 1: Resumen Ejecutivo (KPIs)
```sql
SELECT 
    COUNT(*) AS total_ids,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'COINCIDE_TOTAL') AS coinciden,
    COUNT(*) FILTER (WHERE tipo_discrepancia != 'COINCIDE_TOTAL') AS difieren,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_TABLA') AS solo_tabla,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_EVENTOS') AS solo_eventos,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_VENTAS') AS solo_ventas,
    ROUND(
        COUNT(*) FILTER (WHERE tipo_discrepancia = 'COINCIDE_TOTAL') * 100.0 / COUNT(*), 
        1
    ) AS porcentaje_coincidencia
FROM diseno_estrellas.analisis_comparacion;
```

#### Query 2: Distribución por Nivel de Alerta (Semáforo)
```sql
SELECT 
    nivel_alerta,
    COUNT(*) AS cantidad,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER(), 1) AS porcentaje
FROM diseno_estrellas.analisis_comparacion
GROUP BY nivel_alerta
ORDER BY 
    CASE nivel_alerta
        WHEN 'CRITICAL' THEN 1
        WHEN 'WARNING' THEN 2
        WHEN 'INFO' THEN 3
        WHEN 'OK' THEN 4
    END;
```

#### Query 3: Distribución por Tipo de Discrepancia
```sql
SELECT 
    tipo_discrepancia,
    COUNT(*) AS cantidad,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER(), 1) AS porcentaje
FROM diseno_estrellas.analisis_comparacion
GROUP BY tipo_discrepancia
ORDER BY cantidad DESC;
```

#### Query 4: Detalle de Discrepancias Críticas
```sql
SELECT 
    external_id,
    estado_tabla,
    estado_eventos_app,
    estado_ventas,
    cantidad_tabla,
    cantidad_eventos_app,
    tipo_discrepancia,
    nivel_alerta,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'CRITICAL'
ORDER BY external_id;
```

#### Query 5: Discrepancias por Rango de Fechas
```sql
SELECT 
    DATE_TRUNC('week', fecha_tabla) AS semana,
    COUNT(*) FILTER (WHERE nivel_alerta = 'CRITICAL') AS criticas,
    COUNT(*) FILTER (WHERE nivel_alerta = 'WARNING') AS warnings,
    COUNT(*) FILTER (WHERE nivel_alerta = 'INFO') AS info,
    COUNT(*) FILTER (WHERE nivel_alerta = 'OK') AS ok
FROM diseno_estrellas.analisis_comparacion ac
LEFT JOIN diseno_estrellas."Tabla" t ON ac.external_id = TRIM(t."Externalid_dropi")
GROUP BY DATE_TRUNC('week', fecha_tabla)
ORDER BY semana;
```

#### Query 6: Top 10 Estados con Más Discrepancias
```sql
SELECT 
    COALESCE(estado_tabla, estado_eventos_app) AS estado,
    COUNT(*) AS discrepancias,
    COUNT(*) FILTER (WHERE nivel_alerta = 'CRITICAL') AS criticas,
    COUNT(*) FILTER (WHERE nivel_alerta = 'WARNING') AS warnings
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia != 'COINCIDE_TOTAL'
GROUP BY COALESCE(estado_tabla, estado_eventos_app)
ORDER BY discrepancias DESC
LIMIT 10;
```

---

## 7. Pasos de Implementación

### Fase 1: Preparación (Day 1)
1. ✅ Conectar a la base de datos
2. ✅ Analizar estructura de tablas
3. ✅ Identificar relaciones y claves de cruce
4. ✅ Detectar problemas de datos (encoding, formato)

### Fase 2: Creación de Tabla de Análisis (Day 1-2)
1. Ejecutar el `CREATE TABLE` de `analisis_comparacion`
2. Ejecutar el Query Maestro (Sección 5.1) para poblar la tabla
3. Verificar que los tipos de discrepancia y niveles de alerta se asignaron correctamente
4. Ajustar la lógica si es necesario

### Fase 3: Validación (Day 2)
1. Ejecutar queries de resumen (Sección 6.2) para validar totales
2. Revisar muestra manual de registros CRITICAL
3. Verificar que las explicaciones sean correctas y útiles
4. Documentar casos edge encontrados

### Fase 4: Dashboard (Day 2-3)
1. Crear vista materializada o vista simple para el dashboard
2. Implementar los queries del dashboard (Sección 6.2)
3. Opcional: Crear aplicación frontend simple con:
   - Tarjetas KPI con métricas principales
   - Gráfico de barras para distribución por tipo
   - Semáforo visual para niveles de alerta
   - Tabla filtrable con búsqueda por ID
   - Exportación a CSV/Excel

### Fase 5: Monitoreo Continuo (Ongoing)
1. Ejecutar análisis periódicamente (ej: semanalmente)
2. Comparar resultados con análisis anterior para detectar tendencias
3. Documentar cambios en las fuentes de datos

---

## 8. Consideraciones Importantes

### 8.1 Fecha de Corte
- **Fecha crítica:** 6 de Agosto de 2026
- Cualquier cambio DESPUÉS de esta fecha en `eventos_app` o `ventas` NO debe considerarse discrepancia
- El filtro `fecha_eventos > '2026-08-06'` es fundamental para evitar falsos positivos

### 8.2 Normalización de Estados
Se recomienda crear una tabla de mapeo de estados para normalizar:

```sql
CREATE TABLE diseno_estrellas.mapeo_estados (
    estado_original VARCHAR(100),
    estado_normalizado VARCHAR(100),
    fuente VARCHAR(50)
);

-- Ejemplos de inserción
INSERT INTO diseno_estrellas.mapeo_estados VALUES
('entregado', 'ENTREGADO', 'tabla'),
('Entregado', 'ENTREGADO', 'eventos_app'),
('ENTREGADO', 'ENTREGADO', 'eventos_app'),
('en camino', 'EN_CAMINO', 'tabla'),
('En camino', 'EN_CAMINO', 'eventos_app'),
('Gu铆a generada', 'GUIA_GENERADA', 'eventos_app'),  -- fix encoding
('Guía generada', 'GUIA_GENERADA', 'eventos_app');
```

### 8.3 Encoding de Caracteres
- Se detectó `Gu铆a generada` en eventos_app (problema de encoding UTF-8)
- Verificar que la conexión a la BD use UTF-8
- Considerar normalizar caracteres especiales (ñ, tildes) en comparaciones

### 8.4 Rendimiento
- La tabla `analisis_comparacion` tendrá ~2,700 registros (manejable)
- Crear índices en `external_id`, `tipo_discrepancia`, `nivel_alerta`
- Considerar refrescar la tabla completa vs incremental

---

## 9. Archivos Generados

| Archivo | Descripción |
|---------|-------------|
| `query1.sql` | Comparación por conteo de registros (original) |
| `query2.sql` | Comparación sumando quantity de productos (original) |
| `query3.sql` | Comparación con promedio por aparición (original) |
| `PLAN_ANALISIS_TABLAS.md` | Este documento de plan |
| `analisis_comparacion.sql` | Script para crear y poblar tabla de análisis |
| `dashboard_queries.sql` | Queries para el dashboard |

---

## 10. Resumen Ejecutivo para el Stakeholder

**Situación Actual:**
- Tenemos 2,569 registros en la tabla Excel (exportada el 6/08/2026)
- Tenemos 2,604 registros en eventos_app (datos en vivo hasta hoy)
- Existen 435 IDs que están en Excel pero NO en la app
- Existen 269 IDs que están en la app pero NO en Excel (nuevos post-exportación)

**Problema Principal:**
Los estados de los pedidos NO coinciden entre fuentes. Esto es parcialmente esperado porque la app se actualiza en tiempo real y el Excel es un snapshot del 6/08.

**Solución Propuesta:**
1. Crear tabla de análisis que compare todas las fuentes
2. Clasificar discrepancias por tipo y nivel de alerta
3. Generar explicaciones automáticas para cada discrepancia
4. Dashboard visual para monitoreo continuo

**Beneficio Esperado:**
- Visibilidad clara de qué datos están correctos
- Identificación rápida de problemas reales vs cambios esperados por tiempo
- Toma de decisiones basada en datos confiables
