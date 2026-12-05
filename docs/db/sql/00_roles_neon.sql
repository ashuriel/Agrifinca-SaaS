-- =============================================================================
-- AgriNexo / Everfield-SaaS — KAN-23
-- Script 00: Roles y privilegios base de PostgreSQL 17 (Neon)
-- Autor: Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)
-- Ejecutar como: neondb_owner sobre el endpoint directo de Neon.
-- Nota: Reemplazar las contraseñas desde el gestor de secretos antes de ejecutar.
-- =============================================================================

-- 1) Roles de conexión (ejecutar como neondb_owner)
CREATE ROLE migrador_bd LOGIN PASSWORD '<desde-gestor-de-secretos>'
    NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
CREATE ROLE app_ejecucion LOGIN PASSWORD '<desde-gestor-de-secretos>'
    NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;

-- 2) Base y esquema: migrador_bd crea (y por tanto posee) todos los objetos
REVOKE ALL ON DATABASE neondb FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE neondb TO migrador_bd;
GRANT CONNECT ON DATABASE neondb TO app_ejecucion;

REVOKE CREATE ON SCHEMA public FROM PUBLIC;   -- ya es el valor por defecto en PostgreSQL 15+
GRANT USAGE, CREATE ON SCHEMA public TO migrador_bd;
GRANT USAGE ON SCHEMA public TO app_ejecucion;

-- 3) Límites del rol de ejecución (aplican también a conexiones del pooler)
ALTER ROLE app_ejecucion SET statement_timeout = '15s';
ALTER ROLE app_ejecucion SET lock_timeout = '5s';
ALTER ROLE app_ejecucion SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE app_ejecucion SET search_path = public;
