-- Comprueba las reglas y al final deshace todo: no deja datos de prueba.
-- Uso: psql -d cobranza -f pruebas/pruebas.sql
\set ON_ERROR_STOP on
SET client_encoding = 'UTF8';
\pset format unaligned
\pset tuples_only on
BEGIN;
SET search_path = cobranza;

CREATE FUNCTION pg_temp.ok(que TEXT, bien BOOLEAN) RETURNS TEXT LANGUAGE plpgsql AS $$
BEGIN IF bien IS NOT TRUE THEN RAISE EXCEPTION 'FALLÓ: %', que; END IF; RETURN 'ok  ' || que; END $$;
-- Pasa solo si la instrucción es rechazada con el código esperado
CREATE FUNCTION pg_temp.rechaza(que TEXT, instruccion TEXT, codigo TEXT) RETURNS TEXT LANGUAGE plpgsql AS $$
BEGIN
    BEGIN EXECUTE instruccion;
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE = codigo THEN RETURN 'ok  ' || que; END IF;
        RAISE EXCEPTION 'FALLÓ: % (se esperaba % y llegó %: %)', que, codigo, SQLSTATE, SQLERRM;
    END;
    RAISE EXCEPTION 'FALLÓ: % (se permitió)', que;
END $$;

-- Pone al día las alertas de la cartera, para contar después solo las del caso de prueba
DO $$ BEGIN PERFORM cobranza.generar_alertas(); END $$;

-- Un caso conocido: debe 1000, venció hace 73 días, 36.5% anual
INSERT INTO clientes (nombre, apellido, email) VALUES ('Prueba', 'Uno', 'prueba@example.com');
INSERT INTO deudas (cliente_id, agente_id, tipo, monto_original, tasa_anual, inicio, vence)
VALUES ((SELECT id FROM clientes WHERE email = 'prueba@example.com'), 1, 'prestamo', 1000, 36.5, CURRENT_DATE - 200, CURRENT_DATE - 73);
SELECT MAX(id) AS d FROM deudas \gset

SELECT pg_temp.ok('días de mora', dias_mora = 73 AND tramo = '61-90') FROM cartera_vencida WHERE deuda_id = :d;
SELECT pg_temp.ok('interés estimado: 1000 x 36.5% x 73/365 = 73', interes_estimado = 73.00) FROM cartera_vencida WHERE deuda_id = :d;
SELECT pg_temp.ok('tramos en sus límites', ARRAY[tramo_mora(0), tramo_mora(30), tramo_mora(31), tramo_mora(60), tramo_mora(90), tramo_mora(91)] = ARRAY['al corriente','1-30','31-60','31-60','61-90','90+']);

INSERT INTO pagos (deuda_id, monto, metodo, referencia) VALUES (:d, 400, 'efectivo', 'P1');
SELECT pg_temp.ok('un pago baja el saldo', saldo = 600) FROM saldos WHERE deuda_id = :d;
SELECT pg_temp.rechaza('no se puede pagar de más', format('INSERT INTO pagos (deuda_id, monto, metodo, referencia) VALUES (%s, 600.01, ''efectivo'', ''P2'')', :d), '23514');
SELECT pg_temp.rechaza('tampoco corrigiendo un pago', 'UPDATE pagos SET monto = 1000.01 WHERE referencia = ''P1''', '23514');
SELECT pg_temp.rechaza('ni bajando el monto de la deuda', format('UPDATE deudas SET monto_original = 399 WHERE id = %s', :d), '23514');
SELECT pg_temp.rechaza('no se repite una referencia', format('INSERT INTO pagos (deuda_id, monto, metodo, referencia) VALUES (%s, 1, ''efectivo'', ''P1'')', :d), '23505');
SELECT pg_temp.rechaza('no hay pagos con fecha futura', format('INSERT INTO pagos (deuda_id, fecha, monto, metodo, referencia) VALUES (%s, CURRENT_DATE + 1, 1, ''efectivo'', ''P3'')', :d), '23514');
SELECT pg_temp.rechaza('no hay pagos negativos', format('INSERT INTO pagos (deuda_id, monto, metodo, referencia) VALUES (%s, -5, ''efectivo'', ''P4'')', :d), '23514');
SELECT pg_temp.rechaza('una promesa exige fecha y monto', format('INSERT INTO interacciones (deuda_id, agente_id, canal, resultado) VALUES (%s, 1, ''llamada'', ''promesa'')', :d), '23514');
SELECT pg_temp.rechaza('no se borra un cliente con deudas', 'DELETE FROM clientes WHERE email = ''prueba@example.com''', '23503');

SELECT crear_plan(:d, 7, 'mensual', CURRENT_DATE + 10) AS plan \gset
SELECT pg_temp.ok('las cuotas suman el saldo exacto', SUM(monto) = 600 AND COUNT(*) = 7) FROM cuotas WHERE plan_id = :plan;
SELECT pg_temp.rechaza('solo un plan activo por deuda', format('SELECT crear_plan(%s, 3, ''mensual'', CURRENT_DATE + 10)', :d), '23505');

INSERT INTO interacciones (deuda_id, agente_id, cuando, canal, resultado, promesa_fecha, promesa_monto)
VALUES (:d, 1, CURRENT_DATE - 20, 'llamada', 'promesa', CURRENT_DATE - 15, 100), (:d, 1, CURRENT_DATE, 'llamada', 'promesa', CURRENT_DATE + 3, 400), (:d, 1, CURRENT_DATE, 'llamada', 'promesa', CURRENT_DATE + 3, 401);
SELECT pg_temp.ok('promesa rota, cumplida y pendiente', array_agg(estado ORDER BY promesa_fecha, promesa_monto) = ARRAY['rota','cumplida','pendiente']) FROM promesas WHERE deuda_id = :d;

SELECT pg_temp.ok('se crean alertas nuevas', generar_alertas() = 2);
SELECT pg_temp.ok('repetir las alertas no las duplica', generar_alertas() = 0);

SELECT pg_temp.ok('lo recaudado por agente cuadra con los pagos', (SELECT SUM(recaudado) FROM efectividad_agentes) = (SELECT SUM(monto) FROM pagos));

INSERT INTO pagos (deuda_id, monto, metodo, referencia) VALUES (:d, 600, 'tarjeta', 'P5');
SELECT pg_temp.ok('al liquidar, el plan termina', estado = 'terminado') FROM planes_pago WHERE id = :plan;
SELECT pg_temp.ok('y sale de la cartera vencida', NOT EXISTS (SELECT 1 FROM cartera_vencida WHERE deuda_id = :d));
SELECT pg_temp.rechaza('una deuda liquidada no admite plan', format('SELECT crear_plan(%s, 3, ''mensual'', CURRENT_DATE + 10)', :d), 'P0001');

UPDATE clientes SET telefono = '5559999999' WHERE email = 'prueba@example.com';
SELECT pg_temp.ok('la auditoría guarda el antes y el después', antes ->> 'telefono' IS NULL AND despues ->> 'telefono' = '5559999999')
FROM auditoria WHERE tabla = 'clientes' ORDER BY id DESC LIMIT 1;

SELECT pg_temp.ok('ninguna deuda quedó con saldo negativo', NOT EXISTS (SELECT 1 FROM saldos WHERE saldo < 0));
ROLLBACK;
\echo Todas las pruebas pasaron.
