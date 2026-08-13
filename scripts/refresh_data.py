#!/usr/bin/env python3
"""
Refresca los archivos JSON del dashboard desde PostgreSQL.

Uso:
  python scripts/refresh_data.py

Variables de entorno (opcionales):
  DB_HOST     (default: 187.77.206.165)
  DB_PORT     (default: 5432)
  DB_NAME     (default: estrellas_semaforo)
  DB_USER     (default: postgres)
  DB_PASSWORD (obligatorio, o pasar como argumento --password)
"""

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parent.parent
DASHBOARD_DIR = REPO_ROOT / "dashboard"
SCRIPTS_DIR = REPO_ROOT / "scripts"


def run_psql(sql: str, db: str, host: str, port: str, user: str, password: str) -> str:
    """Ejecuta SQL con psql y devuelve la salida sin encabezado."""
    env = os.environ.copy()
    env["PGPASSWORD"] = password
    result = subprocess.run(
        [
            "psql",
            "-h", host,
            "-p", port,
            "-U", user,
            "-d", db,
            "-At",  # unaligned, tuples only
            "-c", sql,
        ],
        env=env,
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout.strip()


def refresh(db_host, db_port, db_name, db_user, db_password):
    print(f"[refresh] Conectando a {db_user}@{db_host}:{db_port}/{db_name} ...")

    # 1) Reconstruir tabla analisis_comparacion
    print("[refresh] (1/4) Ejecutando scripts/analisis_comparacion.sql ...")
    sql_create = (SCRIPTS_DIR / "analisis_comparacion.sql").read_text(encoding="utf-8")
    env = os.environ.copy()
    env["PGPASSWORD"] = db_password
    subprocess.run(
        ["psql", "-h", db_host, "-p", db_port, "-U", db_user, "-d", db_name,
         "-v", "ON_ERROR_STOP=1"],
        input=sql_create,
        env=env,
        text=True,
        check=True,
    )

    # 2) Exportar todos los registros a all_records.json
    print("[refresh] (2/4) Exportando all_records.json ...")
    sql_all = """
        SELECT json_agg(t) FROM (
          SELECT external_id, existe_en_tabla, existe_en_eventos_app, existe_en_ventas,
                 estado_tabla, estado_eventos_app, estado_ventas,
                 cantidad_tabla, apariciones_eventos, cantidad_eventos_app, cantidad_ventas,
                 productos_por_aparicion, es_falso_positivo_cantidad,
                 fecha_tabla, fecha_eventos, fecha_ventas,
                 tipo_discrepancia, nivel_alerta, explicacion
          FROM diseno_estrellas.analisis_comparacion
          ORDER BY id
        ) t;
    """
    out = run_psql(sql_all, db_name, db_host, db_port, db_user, db_password)
    (DASHBOARD_DIR / "all_records.json").write_text(out, encoding="utf-8")

    # 3) KPIs
    print("[refresh] (3/4) Exportando kpis.json ...")
    sql_kpis = """
        SELECT json_build_object(
          'total_ids', total_ids, 'coinciden', coinciden, 'difieren', difieren,
          'solo_tabla', solo_tabla, 'solo_eventos', solo_eventos, 'solo_ventas', solo_ventas,
          'estado_difiere', estado_difiere, 'cantidad_difiere', cantidad_difiere,
          'ambos_difieren', ambos_difieren, 'falsos_positivos_eliminados', falsos_positivos_eliminados,
          'criticas', criticas, 'warnings', warnings, 'info', info, 'ok', ok,
          'porcentaje_coincidencia', porcentaje_coincidencia
        )
        FROM (
          SELECT COUNT(*) AS total_ids,
                 COUNT(*) FILTER (WHERE tipo_discrepancia = 'COINCIDE_TOTAL') AS coinciden,
                 COUNT(*) FILTER (WHERE tipo_discrepancia != 'COINCIDE_TOTAL') AS difieren,
                 COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_TABLA') AS solo_tabla,
                 COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_EVENTOS') AS solo_eventos,
                 COUNT(*) FILTER (WHERE tipo_discrepancia = 'SOLO_EN_VENTAS') AS solo_ventas,
                 COUNT(*) FILTER (WHERE tipo_discrepancia LIKE 'ESTADO%') AS estado_difiere,
                 COUNT(*) FILTER (WHERE tipo_discrepancia = 'CANTIDAD_DIFIERE') AS cantidad_difiere,
                 COUNT(*) FILTER (WHERE tipo_discrepancia = 'ESTADO_Y_CANTIDAD_DIFIERE') AS ambos_difieren,
                 COUNT(*) FILTER (WHERE es_falso_positivo_cantidad = TRUE) AS falsos_positivos_eliminados,
                 COUNT(*) FILTER (WHERE nivel_alerta = 'CRITICAL') AS criticas,
                 COUNT(*) FILTER (WHERE nivel_alerta = 'WARNING') AS warnings,
                 COUNT(*) FILTER (WHERE nivel_alerta = 'INFO') AS info,
                 COUNT(*) FILTER (WHERE nivel_alerta = 'OK') AS ok,
                 ROUND(COUNT(*) FILTER (WHERE tipo_discrepancia = 'COINCIDE_TOTAL') * 100.0 / COUNT(*), 1) AS porcentaje_coincidencia
          FROM diseno_estrellas.analisis_comparacion
        ) k;
    """
    out = run_psql(sql_kpis, db_name, db_host, db_port, db_user, db_password)
    (DASHBOARD_DIR / "kpis.json").write_text(out, encoding="utf-8")

    # 4) semáforo + tipos
    print("[refresh] (4/4) Exportando semaforo.json + tipos.json ...")
    sql_semaforo = """
        SELECT json_agg(row_to_json(t))
        FROM (
          SELECT nivel_alerta, COUNT(*)::int AS cantidad,
                 ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER(), 1) AS porcentaje
          FROM diseno_estrellas.analisis_comparacion
          GROUP BY nivel_alerta
          ORDER BY CASE nivel_alerta
            WHEN 'CRITICAL' THEN 1 WHEN 'WARNING' THEN 2
            WHEN 'INFO' THEN 3 WHEN 'OK' THEN 4
          END
        ) t;
    """
    out = run_psql(sql_semaforo, db_name, db_host, db_port, db_user, db_password)
    (DASHBOARD_DIR / "semaforo.json").write_text(out, encoding="utf-8")

    sql_tipos = """
        SELECT json_agg(row_to_json(t))
        FROM (
          SELECT tipo_discrepancia, COUNT(*)::int AS cantidad,
                 ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER(), 1) AS porcentaje
          FROM diseno_estrellas.analisis_comparacion
          GROUP BY tipo_discrepancia
          ORDER BY cantidad DESC
        ) t;
    """
    out = run_psql(sql_tipos, db_name, db_host, db_port, db_user, db_password)
    (DASHBOARD_DIR / "tipos.json").write_text(out, encoding="utf-8")

    print(f"[refresh] OK. Archivos actualizados en {DASHBOARD_DIR}")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--host", default=os.environ.get("DB_HOST", "187.77.206.165"))
    p.add_argument("--port", default=os.environ.get("DB_PORT", "5432"))
    p.add_argument("--db",   default=os.environ.get("DB_NAME", "estrellas_semaforo"))
    p.add_argument("--user", default=os.environ.get("DB_USER", "postgres"))
    p.add_argument("--password", default=os.environ.get("DB_PASSWORD"))
    args = p.parse_args()

    if not args.password:
        sys.exit("ERROR: Define DB_PASSWORD (variable de entorno o --password)")

    refresh(args.host, args.port, args.db, args.user, args.password)


if __name__ == "__main__":
    main()