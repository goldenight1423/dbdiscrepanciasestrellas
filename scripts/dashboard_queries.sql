-- =====================================================
-- QUERIES PARA DASHBOARD DE ANÁLISIS
-- Base de datos: estrellas_semaforo
-- Schema: diseno_estrellas
-- 
-- CORREGIDO: Incorpora lógica de query3
-- =====================================================

-- ============================================================
-- QUERY 1: RESUMEN EJECUTIVO (KPIs)
-- ============================================================
SELECT 
    COUNT(*) AS total_ids,
    
    -- Por tipo de discrepancia
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'COINCIDE_TOTAL') AS coinciden,
    COUNT(*) FILTER (WHERE tipo_discrepancia != 'COINCIDE_TOTAL') AS difieren,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_TABLA') AS solo_tabla,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_EVENTOS') AS solo_eventos,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_VENTAS') AS solo_ventas,
    COUNT(*) FILTER (WHERE tipo_discrepancia LIKE 'ESTADO%') AS estado_difiere,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'CANTIDAD_DIFIERE') AS cantidad_difiere,
    COUNT(*) FILTER (WHERE tipo_discrepancia = 'ESTADO_Y_CANTIDAD_DIFIERE') AS ambos_difieren,
    COUNT(*) FILTER (WHERE es_falso_positivo_cantidad = TRUE) AS falsos_positivos_eliminados,
    
    -- Por nivel de alerta
    COUNT(*) FILTER (WHERE nivel_alerta = 'CRITICAL') AS criticas,
    COUNT(*) FILTER (WHERE nivel_alerta = 'WARNING') AS warnings,
    COUNT(*) FILTER (WHERE nivel_alerta = 'INFO') AS info,
    COUNT(*) FILTER (WHERE nivel_alerta = 'OK') AS ok,
    
    -- Porcentaje de coincidencia
    ROUND(
        COUNT(*) FILTER (WHERE tipo_discrepancia = 'COINCIDE_TOTAL') * 100.0 / COUNT(*), 
        1
    ) AS porcentaje_coincidencia
FROM diseno_estrellas.analisis_comparacion;

-- ============================================================
-- QUERY 2: DISTRIBUCIÓN POR NIVEL DE ALERTA (Semáforo)
-- ============================================================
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

-- ============================================================
-- QUERY 3: DISTRIBUCIÓN POR TIPO DE DISCREPANCIA
-- ============================================================
SELECT 
    tipo_discrepancia,
    COUNT(*) AS cantidad,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER(), 1) AS porcentaje
FROM diseno_estrellas.analisis_comparacion
GROUP BY tipo_discrepancia
ORDER BY cantidad DESC;

-- ============================================================
-- QUERY 4: DETALLE DE DISCREPANCIAS CRÍTICAS
-- ============================================================
SELECT 
    external_id,
    estado_tabla,
    estado_eventos_app,
    cantidad_tabla,
    cantidad_eventos_app,
    productos_por_aparicion,
    fecha_tabla,
    fecha_eventos::date,
    tipo_discrepancia,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'CRITICAL'
ORDER BY fecha_tabla DESC, external_id;

-- ============================================================
-- QUERY 5: DETALLE DE WARNINGS
-- ============================================================
SELECT 
    external_id,
    estado_tabla,
    estado_eventos_app,
    cantidad_tabla,
    cantidad_eventos_app,
    productos_por_aparicion,
    tipo_discrepancia,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE nivel_alerta = 'WARNING'
ORDER BY external_id;

-- ============================================================
-- QUERY 6: SOLO EN TABLA (posibles datos faltantes en app)
-- ============================================================
SELECT 
    external_id,
    estado_tabla,
    cantidad_tabla,
    fecha_tabla,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'SOLO_EN_TABLA'
ORDER BY fecha_tabla DESC;

-- ============================================================
-- QUERY 7: SOLO EN EVENTOS (nuevos post-exportación)
-- ============================================================
SELECT 
    external_id,
    estado_eventos_app,
    cantidad_eventos_app,
    fecha_eventos::date,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia = 'SOLO_EN_EVENTOS'
ORDER BY fecha_eventos DESC;

-- ============================================================
-- QUERY 8: FALSOS POSITIVOS DETECTADOS POR QUERY3
-- (registros que parecían discrepar pero en realidad coinciden)
-- ============================================================
SELECT 
    external_id,
    cantidad_tabla,
    apariciones_eventos,
    cantidad_eventos_app,
    productos_por_aparicion,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE es_falso_positivo_cantidad = TRUE
ORDER BY external_id;

-- ============================================================
-- QUERY 9: TOP 10 ESTADOS CON MÁS DISCREPANCIAS
-- ============================================================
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

-- ============================================================
-- QUERY 10: COMPARACIÓN REAL DE CANTIDADES (sin falsos positivos)
-- Solo IDs donde la cantidad REALMENTE difiere
-- ============================================================
SELECT 
    external_id,
    estado_tabla,
    estado_eventos_app,
    cantidad_tabla,
    apariciones_eventos,
    cantidad_eventos_app,
    productos_por_aparicion,
    cantidad_tabla - cantidad_eventos_app AS diferencia_real,
    explicacion
FROM diseno_estrellas.analisis_comparacion
WHERE tipo_discrepancia IN ('CANTIDAD_DIFIERE', 'ESTADO_Y_CANTIDAD_DIFIERE')
ORDER BY ABS(cantidad_tabla - cantidad_eventos_app) DESC;

-- ============================================================
-- QUERY 11: RESUMEN POR FUENTE
-- ============================================================
SELECT 
    'Tabla (Excel)' AS fuente,
    COUNT(*) AS registros,
    MIN(fecha_tabla) AS fecha_min,
    MAX(fecha_tabla) AS fecha_max
FROM diseno_estrellas.analisis_comparacion
WHERE existe_en_tabla = TRUE
UNION ALL
SELECT 
    'Eventos App',
    COUNT(*),
    MIN(fecha_eventos::date),
    MAX(fecha_eventos::date)
FROM diseno_estrellas.analisis_comparacion
WHERE existe_en_eventos_app = TRUE
UNION ALL
SELECT 
    'Ventas',
    COUNT(*),
    MIN(fecha_ventas::date),
    MAX(fecha_ventas::date)
FROM diseno_estrellas.analisis_comparacion
WHERE existe_en_ventas = TRUE;

-- ============================================================
-- QUERY 12: BÚSQUEDA POR ID ESPECÍFICO
-- Reemplazar 'ID_A_BUSCAR' con el ID deseado
-- ============================================================
-- SELECT *
-- FROM diseno_estrellas.analisis_comparacion
-- WHERE external_id = 'ID_A_BUSCAR';
