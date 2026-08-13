-- =====================================================
-- SCRIPT: Crear y poblar tabla de análisis comparativo
-- Base de datos: estrellas_semaforo
-- Schema: diseno_estrellas
-- Fecha de corte: 2026-08-06
-- 
-- CORRECCIÓN: Incorpora lógica de query3 (filtro de
-- productos_por_aparicion para eliminar falsos positivos)
-- =====================================================

-- Paso 1: Crear tabla de análisis
DROP TABLE IF EXISTS diseno_estrellas.analisis_comparacion;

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

-- Paso 2: Crear índices para rendimiento
CREATE INDEX idx_analisis_external_id ON diseno_estrellas.analisis_comparacion(external_id);
CREATE INDEX idx_analisis_tipo ON diseno_estrellas.analisis_comparacion(tipo_discrepancia);
CREATE INDEX idx_analisis_nivel ON diseno_estrellas.analisis_comparacion(nivel_alerta);
CREATE INDEX idx_analisis_nivel_tipo ON diseno_estrellas.analisis_comparacion(nivel_alerta, tipo_discrepancia);
CREATE INDEX idx_analisis_falso_positivo ON diseno_estrellas.analisis_comparacion(es_falso_positivo_cantidad);

-- Paso 3: Poblar tabla con análisis comparativo
INSERT INTO diseno_estrellas.analisis_comparacion (
    external_id,
    existe_en_tabla,
    existe_en_eventos_app,
    existe_en_ventas,
    estado_tabla,
    estado_eventos_app,
    estado_ventas,
    cantidad_tabla,
    apariciones_eventos,
    cantidad_eventos_app,
    cantidad_ventas,
    productos_por_aparicion,
    es_falso_positivo_cantidad,
    fecha_tabla,
    fecha_eventos,
    fecha_ventas,
    tipo_discrepancia,
    nivel_alerta,
    explicacion
)
WITH 
-- Paso A: Conteo en Tabla (cada fila = 1 producto)
tabla_conteo AS (
    SELECT
        NULLIF(TRIM("Externalid_dropi"), '') AS id,
        COUNT(*) AS cantidad,
        (ARRAY_AGG(order_final_status ORDER BY "Fecha_sin_hora_UTC" DESC))[1] AS ultimo_estado,
        MAX("Fecha_sin_hora_UTC") AS ultima_fecha
    FROM diseno_estrellas."Tabla"
    WHERE NULLIF(TRIM("Externalid_dropi"), '') IS NOT NULL
    GROUP BY NULLIF(TRIM("Externalid_dropi"), '')
),

-- Paso B: Conteo en eventos_app (cada evento puede tener N productos)
eventos_conteo AS (
    SELECT
        NULLIF(TRIM(idpayload), '') AS id,
        COUNT(*) AS apariciones,
        SUM(COALESCE(payloadproductsquantity, 0)) AS cantidad_productos,
        (ARRAY_AGG(status ORDER BY fecha_evento DESC))[1] AS ultimo_estado,
        MAX(fecha_evento) AS ultima_fecha
    FROM diseno_estrellas.eventos_app
    WHERE NULLIF(TRIM(idpayload), '') IS NOT NULL
    GROUP BY NULLIF(TRIM(idpayload), '')
),

-- Paso C: Conteo en ventas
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

-- Paso D: Cruce completo + cálculo de productos_por_aparicion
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
        COALESCE(e.apariciones, 0) AS apariciones_eventos,
        COALESCE(e.cantidad_productos, 0) AS cantidad_eventos_app,
        COALESCE(v.cantidad, 0) AS cantidad_ventas,
        
        -- Promedio de productos por evento (de query3)
        CASE
            WHEN COALESCE(e.apariciones, 0) = 0 THEN NULL
            ELSE e.cantidad_productos::NUMERIC / e.apariciones
        END AS productos_por_aparicion,
        
        t.ultima_fecha AS fecha_tabla,
        e.ultima_fecha AS fecha_eventos,
        v.ultima_fecha AS fecha_ventas
        
    FROM tabla_conteo t
    FULL OUTER JOIN eventos_conteo e ON e.id = t.id
    FULL OUTER JOIN ventas_conteo v ON v.id = COALESCE(t.id, e.id)
),

-- Paso E: Clasificación con lógica de query3 integrada
clasificacion AS (
    SELECT
        *,
        
        -- ¿Es falso positivo de cantidad? (de query3)
        -- Ocurre cuando cantidad_tabla != cantidad_eventos_app
        -- PERO cantidad_tabla == productos_por_aparicion
        CASE
            WHEN existe_en_tabla AND existe_en_eventos_app
                AND cantidad_tabla <> cantidad_eventos_app
                AND productos_por_aparicion IS NOT NULL
                AND cantidad_tabla = productos_por_aparicion
                THEN TRUE
            ELSE FALSE
        END AS es_falso_positivo,
        
        -- Tipo de discrepancia (CORREGIDO con lógica de query3)
        CASE
            -- Coincidencia directa: misma cantidad de productos
            WHEN existe_en_tabla AND existe_en_eventos_app
                AND cantidad_tabla = cantidad_eventos_app
                THEN 'COINCIDE_TOTAL'
            
            -- Coincidencia vía productos_por_aparicion (query3)
            -- cantidad_tabla != cantidad_eventos_app PERO
            -- cantidad_tabla == productos_por_aparicion
            WHEN existe_en_tabla AND existe_en_eventos_app
                AND cantidad_tabla <> cantidad_eventos_app
                AND productos_por_aparicion IS NOT NULL
                AND cantidad_tabla = productos_por_aparicion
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
                AND (productos_por_aparicion IS NULL OR cantidad_tabla <> productos_por_aparicion)
                THEN 'ESTADO_Y_CANTIDAD_DIFIERE'
                
            WHEN existe_en_tabla AND existe_en_eventos_app
                AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
                THEN 'ESTADO_DIFIERE_TABLA_EVENTOS'
                
            WHEN existe_en_tabla AND existe_en_eventos_app
                AND cantidad_tabla <> cantidad_eventos_app
                AND (productos_por_aparicion IS NULL OR cantidad_tabla <> productos_por_aparicion)
                THEN 'CANTIDAD_DIFIERE'
                
            ELSE 'REQUIERE_REVISION'
        END AS tipo_discrepancia_raw
        
    FROM comparacion
)

SELECT
    external_id,
    existe_en_tabla,
    existe_en_eventos_app,
    existe_en_ventas,
    estado_tabla,
    estado_eventos_app,
    estado_ventas,
    cantidad_tabla,
    apariciones_eventos,
    cantidad_eventos_app,
    cantidad_ventas,
    productos_por_aparicion,
    es_falso_positivo,
    fecha_tabla,
    fecha_eventos,
    fecha_ventas,
    
    -- Tipo de discrepancia final
    tipo_discrepancia_raw AS tipo_discrepancia,
    
    -- Nivel de alerta (CORREGIDO)
    CASE
        -- OK: todo coincide (incluye coincidencia vía productos_por_aparicion)
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) = LOWER(TRIM(estado_eventos_app))
            THEN 'OK'
            
        -- OK: coincide en cantidad pero estado difiere post-exportación
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND fecha_eventos > '2026-08-06'
            THEN 'OK'
            
        -- OK: coincide en cantidad pero estado difiere (normalizar formato)
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND existe_en_tabla AND existe_en_eventos_app
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            THEN 'INFO'
            
        -- INFO: solo en eventos, fecha posterior a exportación (esperado)
        WHEN tipo_discrepancia_raw = 'SOLO_EN_EVENTOS'
            AND fecha_eventos > '2026-08-06'
            THEN 'INFO'
            
        -- WARNING: solo en Tabla (posible dato faltante en app)
        WHEN tipo_discrepancia_raw = 'SOLO_EN_TABLA'
            THEN 'WARNING'
            
        -- WARNING: solo en eventos pero fecha anterior a exportación
        WHEN tipo_discrepancia_raw = 'SOLO_EN_EVENTOS'
            AND fecha_eventos <= '2026-08-06'
            THEN 'WARNING'
            
        -- CRITICAL: estado difiere y fecha anterior a exportación
        WHEN tipo_discrepancia_raw = 'ESTADO_DIFIERE_TABLA_EVENTOS'
            AND fecha_eventos <= '2026-08-06'
            THEN 'CRITICAL'
            
        -- INFO: estado difiere pero fecha posterior (esperado)
        WHEN tipo_discrepancia_raw = 'ESTADO_DIFIERE_TABLA_EVENTOS'
            AND fecha_eventos > '2026-08-06'
            THEN 'INFO'
            
        -- WARNING: cantidad difiere (real, no falso positivo)
        WHEN tipo_discrepancia_raw = 'CANTIDAD_DIFIERE'
            THEN 'WARNING'
            
        -- WARNING: estado y cantidad difieren
        WHEN tipo_discrepancia_raw = 'ESTADO_Y_CANTIDAD_DIFIERE'
            THEN 'WARNING'
            
        ELSE 'WARNING'
    END AS nivel_alerta,
    
    -- Explicación (CORREGIDA con lógica de query3)
    CASE
        -- Coincidencia directa
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND LOWER(TRIM(estado_tabla)) = LOWER(TRIM(estado_eventos_app))
            THEN 'El ID ' || external_id || ' coincide correctamente en todas las fuentes. Cantidad: ' || cantidad_tabla || ' productos.'
            
        -- Coincidencia vía productos_por_aparicion (query3)
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND es_falso_positivo = TRUE
            THEN 'El ID ' || external_id || ' tiene ' || cantidad_tabla || ' filas en Tabla y ' || apariciones_eventos || ' eventos en eventos_app con ' || cantidad_eventos_app || ' productos totales. Aunque el número de eventos difiere, el promedio de productos por evento (' || productos_por_aparicion || ') coincide con la cantidad de Tabla. Equivalencia correcta.'
            
        -- Coincidencia en cantidad pero estado difiere post-exportación
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            AND fecha_eventos > '2026-08-06'
            THEN 'El ID ' || external_id || ' coincide en cantidad (' || cantidad_tabla || ' productos). El estado difiere (''' || COALESCE(estado_tabla, 'NULL') || ''' vs ''' || COALESCE(estado_eventos_app, 'NULL') || ''') pero el cambio es posterior al 06/08/2026, por lo que es esperado.'
            
        -- Coincidencia en cantidad pero estado difiere (mismo período)
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL'
            AND LOWER(TRIM(estado_tabla)) <> LOWER(TRIM(estado_eventos_app))
            THEN 'El ID ' || external_id || ' coincide en cantidad (' || cantidad_tabla || ' productos). El estado difiere (''' || COALESCE(estado_tabla, 'NULL') || ''' vs ''' || COALESCE(estado_eventos_app, 'NULL') || '''). Posible inconsistencia de formato o actualización parcial.'
            
        -- Solo en Tabla
        WHEN tipo_discrepancia_raw = 'SOLO_EN_TABLA'
            THEN 'El ID ' || external_id || ' existe en la tabla Excel (' || cantidad_tabla || ' productos, estado: ' || COALESCE(estado_tabla, 'NULL') || ') pero no en eventos_app ni ventas. Posibles causas: (1) Pedido antiguo sin evento registrado, (2) ID con formato diferente, (3) Evento nunca generado en la app.'
            
        -- Solo en eventos (post-exportación)
        WHEN tipo_discrepancia_raw = 'SOLO_EN_EVENTOS'
            AND fecha_eventos > '2026-08-06'
            THEN 'El ID ' || external_id || ' existe en eventos_app (' || cantidad_eventos_app || ' productos, estado: ' || COALESCE(estado_eventos_app, 'NULL') || ') pero no en la tabla Excel. Es un pedido creado después del 06/08/2026 (fecha de exportación del Excel).'
            
        -- Solo en eventos (pre-exportación)
        WHEN tipo_discrepancia_raw = 'SOLO_EN_EVENTOS'
            AND fecha_eventos <= '2026-08-06'
            THEN 'El ID ' || external_id || ' existe en eventos_app (' || cantidad_eventos_app || ' productos, estado: ' || COALESCE(estado_eventos_app, 'NULL') || ') pero no en la tabla Excel, y su fecha es anterior al 06/08/2026. Posible dato faltante en la exportación.'
            
        -- Solo en ventas
        WHEN tipo_discrepancia_raw = 'SOLO_EN_VENTAS'
            THEN 'El ID ' || external_id || ' existe solo en ventas (' || cantidad_ventas || ' registros, estado: ' || COALESCE(estado_ventas, 'NULL') || '). No está en Tabla ni eventos_app.'
            
        -- Estado difiere (post-exportación)
        WHEN tipo_discrepancia_raw = 'ESTADO_DIFIERE_TABLA_EVENTOS'
            AND fecha_eventos > '2026-08-06'
            THEN 'El ID ' || external_id || ' tiene estado ''' || COALESCE(estado_tabla, 'NULL') || ''' en Tabla y ''' || COALESCE(estado_eventos_app, 'NULL') || ''' en eventos_app. El estado cambió después de la fecha de exportación (06/08/2026). Cantidad: ' || cantidad_tabla || ' productos.'
            
        -- Estado difiere (pre-exportación) - CRÍTICO
        WHEN tipo_discrepancia_raw = 'ESTADO_DIFIERE_TABLA_EVENTOS'
            AND fecha_eventos <= '2026-08-06'
            THEN 'El ID ' || external_id || ' tiene estado ''' || COALESCE(estado_tabla, 'NULL') || ''' en Tabla y ''' || COALESCE(estado_eventos_app, 'NULL') || ''' en eventos_app. DISCREPANCIA REAL: ambos datos son anteriores al 06/08/2026 y deberían coincidir. Cantidad: ' || cantidad_tabla || ' productos.'
            
        -- Cantidad difiere (real, no falso positivo)
        WHEN tipo_discrepancia_raw = 'CANTIDAD_DIFIERE'
            THEN 'El ID ' || external_id || ' tiene ' || cantidad_tabla || ' productos en Tabla y ' || cantidad_eventos_app || ' en eventos_app (apariciones: ' || apariciones_eventos || ', promedio: ' || COALESCE(productos_por_aparicion::TEXT, 'N/A') || '). La cantidad real difiere y NO se explica por múltiples eventos. Verificar si hubo modificación de pedido.'
            
        -- Estado y cantidad difieren
        WHEN tipo_discrepancia_raw = 'ESTADO_Y_CANTIDAD_DIFIERE'
            THEN 'El ID ' || external_id || ' difiere en estado (''' || COALESCE(estado_tabla, 'NULL') || ''' vs ''' || COALESCE(estado_eventos_app, 'NULL') || ''') y en cantidad (' || cantidad_tabla || ' vs ' || cantidad_eventos_app || ' productos, promedio: ' || COALESCE(productos_por_aparicion::TEXT, 'N/A') || '). DISCREPANCIA REAL: no se explica por múltiples eventos.'
            
        ELSE 'El ID ' || external_id || ' requiere revisión manual.'
    END AS explicacion

FROM clasificacion
ORDER BY 
    -- Primero los que no coinciden
    CASE 
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL' THEN 0
        ELSE 1
    END,
    -- Dentro de los que no coinciden, primero los críticos
    CASE 
        WHEN tipo_discrepancia_raw = 'COINCIDE_TOTAL' THEN 0
        ELSE 1
    END,
    external_id;

-- Paso 4: Verificar resultados
SELECT 
    'TOTAL REGISTROS' AS metrica,
    COUNT(*) AS valor
FROM diseno_estrellas.analisis_comparacion
UNION ALL
SELECT 
    'COINCIDE_TOTAL',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'COINCIDE_TOTAL'
UNION ALL
SELECT 
    'SOLO_EN_TABLA',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'SOLO_EN_TABLA'
UNION ALL
SELECT 
    'SOLO_EN_EVENTOS',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'SOLO_EN_EVENTOS'
UNION ALL
SELECT 
    'SOLO_EN_VENTAS',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'SOLO_EN_VENTAS'
UNION ALL
SELECT 
    'ESTADO_DIFIERE',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia LIKE 'ESTADO%'
UNION ALL
SELECT 
    'CANTIDAD_DIFIERE',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'CANTIDAD_DIFIERE'
UNION ALL
SELECT 
    'ESTADO_Y_CANTIDAD',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'ESTADO_Y_CANTIDAD_DIFIERE'
UNION ALL
SELECT 
    'FALSOS_POSITIVOS',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE es_falso_positivo_cantidad = TRUE
UNION ALL
SELECT 
    'CRITICAL',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'CRITICAL'
UNION ALL
SELECT 
    'WARNING',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'WARNING'
UNION ALL
SELECT 
    'INFO',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'INFO'
UNION ALL
SELECT 
    'OK',
    COUNT(*)
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'OK';
