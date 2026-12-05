-- =============================================================================
-- AgriNexo / Everfield-SaaS — KAN-23
-- Script 05: Datos semilla idempotentes de catálogos globales (Alpha)
-- Autor: Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)
-- Uso: catálogos semilla de referencia para migración inicial EF Core y Testcontainers (no ejecutar manualmente fuera de migración en ambientes compartidos).
-- =============================================================================

BEGIN;

SET LOCAL search_path = public;

-- 1. Roles y permisos base (RBAC Alpha)

INSERT INTO public.roles (id, codigo, nombre, descripcion, es_asignable) VALUES
    ('0193a000-0000-7000-8000-000000000001', 'admin',  'Administrador',
     'Owner / Org Admin: usuarios, fincas, políticas y administración global dentro de su organización.', true),
    ('0193a000-0000-7000-8000-000000000002', 'miembro', 'Miembro',
     'Miembro ordinario: consulta y registro según permisos; no administra membresías.', true)
ON CONFLICT DO NOTHING;

INSERT INTO public.permisos (id, codigo, modulo, descripcion) VALUES
    ('0193a000-0000-7000-8000-000000000101', 'organizacion.leer',           'identidad', 'Consultar la organización.'),
    ('0193a000-0000-7000-8000-000000000102', 'organizacion.actualizar',         'identidad', 'Editar datos y setup de la organización.'),
    ('0193a000-0000-7000-8000-000000000103', 'organizacion.miembros.leer',   'identidad', 'Listar miembros y roles.'),
    ('0193a000-0000-7000-8000-000000000104', 'organizacion.miembros.gestionar', 'identidad', 'Incorporar, cambiar rol y desactivar miembros.'),
    ('0193a000-0000-7000-8000-000000000105', 'auditoria.leer',                  'auditoria',    'Consultar la auditoría de la organización.'),
    ('0193a000-0000-7000-8000-000000000106', 'importaciones.gestionar',              'importaciones',  'Crear, validar, confirmar y revertir lotes de importación.'),
    ('0193a000-0000-7000-8000-000000000107', 'adjuntos.leer',            'archivos',    'Descargar adjuntos autorizados.'),
    ('0193a000-0000-7000-8000-000000000108', 'adjuntos.escribir',           'archivos',    'Subir adjuntos.')
ON CONFLICT DO NOTHING;

-- admin: todos los permisos
INSERT INTO public.permisos_rol (rol_id, permiso_id)
SELECT '0193a000-0000-7000-8000-000000000001'::uuid, p.id
FROM public.permisos p
ON CONFLICT DO NOTHING;

-- member: subconjunto
INSERT INTO public.permisos_rol (rol_id, permiso_id)
SELECT '0193a000-0000-7000-8000-000000000002'::uuid, p.id
FROM public.permisos p
WHERE p.codigo IN ('organizacion.leer', 'organizacion.miembros.leer', 'adjuntos.leer', 'adjuntos.escribir')
ON CONFLICT DO NOTHING;


-- 2. Estándares de unidades de medida (incluye medidas agrícolas dominicanas)
INSERT INTO estandares_medida
	(id, codigo, nombre, dimension, numerador_factor, denominador_factor)
VALUES
	('94ab8db6-0aa9-467a-bc62-000000000001', 'm2', 'Metro cuadrado', 'area', 1, 1),
	('94ab8db6-0aa9-467a-bc62-000000000002', 'ha', 'Hectárea', 'area', 10000, 1),
	('94ab8db6-0aa9-467a-bc62-000000000003', 'tarea_do', 'Tarea dominicana', 'area', 62886, 100),
	('94ab8db6-0aa9-467a-bc62-000000000004', 'kg', 'Kilogramo', 'masa', 1, 1),
	('94ab8db6-0aa9-467a-bc62-000000000005', 'lb', 'Libra', 'masa', 45359237, 100000000),
	('94ab8db6-0aa9-467a-bc62-000000000006', 'quintal_do', 'Quintal dominicano', 'masa', 45359237, 1000000),
	('94ab8db6-0aa9-467a-bc62-000000000007', 'l', 'Litro', 'volumen', 1, 1),
	('94ab8db6-0aa9-467a-bc62-000000000008', 'unidad', 'Unidad', 'conteo', 1, 1),
	('94ab8db6-0aa9-467a-bc62-000000000009', 'saco', 'Saco', 'conteo', NULL, NULL)
ON CONFLICT (codigo) DO NOTHING;

-- 3. Aprovisionamiento de unidades estándar para organizaciones existentes
SELECT public.aprovisionar_unidades_estandar(id) FROM public.organizaciones ORDER BY id;

COMMIT;
