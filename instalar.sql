-- Crea todo de una vez, o nada si algo falla. Uso: psql -d cobranza -f instalar.sql
\set ON_ERROR_STOP on
SET client_encoding = 'UTF8';
BEGIN;
\ir sql/01_esquema.sql
\ir sql/02_vistas.sql
\ir sql/03_procesos.sql
\ir sql/04_datos.sql
COMMIT;
