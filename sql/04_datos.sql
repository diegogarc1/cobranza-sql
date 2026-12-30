-- 4. Datos inventados. Ninguna persona, teléfono ni correo es real.
-- Las fechas se calculan desde hoy para que la cartera siempre se vea viva; la semilla mantiene los montos.
SET search_path = cobranza;
DO $$ BEGIN PERFORM setseed(0.42); END $$;

INSERT INTO agentes (nombre, apellido, email, contratado_el) VALUES
('Elena', 'Ruiz', 'elena.ruiz@example.com', '2022-03-10'),   ('David', 'Castro', 'david.castro@example.com', '2022-08-15'),
('Sofía', 'Vega', 'sofia.vega@example.com', '2023-01-20'),   ('Andrés', 'Soto', 'andres.soto@example.com', '2023-05-25'),
('Marta', 'Ibarra', 'marta.ibarra@example.com', '2024-02-01'), ('Iván', 'Luna', 'ivan.luna@example.com', '2024-09-12');

INSERT INTO clientes (nombre, apellido, telefono, email, creado_en)
SELECT n, a, '555000' || LPAD(i::text, 4, '0'), 'cliente' || i || '@example.com', now() - (900 - i * 3) * INTERVAL '1 day'
FROM generate_series(1, 120) i
CROSS JOIN LATERAL (SELECT (ARRAY['Juan','María','Carlos','Ana','Luis','Laura','Pedro','Isabel','Jorge','Carmen','Raúl','Lucía'])[1 + i % 12] AS n,
                           (ARRAY['Pérez','García','López','Martínez','Hernández','Torres','Flores','Ramírez','Morales','Ortiz'])[1 + i / 12 % 10] AS a) x;

INSERT INTO deudas (cliente_id, agente_id, tipo, monto_original, tasa_anual, inicio, vence)
SELECT 1 + (i * 7) % 120, 1 + i % 6, t::tipo_deuda,
       ROUND((CASE t WHEN 'hipoteca' THEN 90000 WHEN 'prestamo' THEN 12000 WHEN 'tarjeta' THEN 4000 ELSE 600 END * (0.5 + random()))::numeric, 2),
       CASE t WHEN 'hipoteca' THEN 11 WHEN 'prestamo' THEN 32 WHEN 'tarjeta' THEN 45 ELSE 0 END,
       v - 180, v
FROM generate_series(1, 200) i
CROSS JOIN LATERAL (SELECT CASE WHEN i % 25 = 0 THEN 'hipoteca' WHEN i % 5 < 2 THEN 'tarjeta' WHEN i % 5 < 4 THEN 'prestamo' ELSE 'servicio' END AS t,
                           CURRENT_DATE + 30 - (i * 37) % 170 AS v) x;

-- La gestión de cada deuda vencida: contactos, promesas, planes y pagos
DO $$
DECLARE d RECORD; k INT; n INT; dia DATE; res resultado; pm NUMERIC; pf DATE; s NUMERIC; r INT := 0; pl INT; q RECORD;
BEGIN
    FOR d IN SELECT * FROM deudas ORDER BY id LOOP
        -- Abono anterior al vencimiento, en cuatro de cada diez deudas
        IF random() < 0.4 THEN
            r := r + 1;
            INSERT INTO pagos (deuda_id, fecha, monto, metodo, referencia)
            VALUES (d.id, LEAST(d.vence, CURRENT_DATE) - 20, ROUND((d.monto_original * (0.1 + random() * 0.3))::numeric, 2), 'transferencia', 'REF' || LPAD(r::text, 5, '0'));
        END IF;
        CONTINUE WHEN d.vence >= CURRENT_DATE - 3;

        n := 1 + FLOOR(random() * 5);
        FOR k IN 1..n LOOP
            dia := d.vence + k * 7 + FLOOR(random() * 4)::int;
            EXIT WHEN dia >= CURRENT_DATE;
            SELECT saldo INTO s FROM saldos WHERE deuda_id = d.id;
            EXIT WHEN s = 0;
            res := CASE WHEN random() < 0.42 THEN 'no_contactado' WHEN random() < 0.35 THEN 'contacto' WHEN random() < 0.85 THEN 'promesa' ELSE 'rechazo' END;
            pm := NULL; pf := NULL;
            IF res = 'promesa' THEN pf := dia + 5; pm := LEAST(s, GREATEST(ROUND(s * (0.2 + random() * 0.8)::numeric, 2), 100)); END IF;
            INSERT INTO interacciones (deuda_id, agente_id, cuando, canal, duracion_seg, resultado, promesa_fecha, promesa_monto)
            VALUES (d.id, d.agente_id, dia + TIME '09:00' + FLOOR(random() * 600) * INTERVAL '1 minute',
                    (ARRAY['llamada','llamada','whatsapp','sms','correo'])[1 + FLOOR(random() * 5)::int]::canal,
                    CASE WHEN res <> 'no_contactado' THEN 60 + FLOOR(random() * 500)::int END, res, pf, pm);
            -- Cerca de la mitad de las promesas se cumple; Elena y Marta logran un poco más
            IF res = 'promesa' AND pf <= CURRENT_DATE AND random() < (CASE WHEN d.agente_id IN (1, 5) THEN 0.62 ELSE 0.45 END) THEN
                r := r + 1;
                INSERT INTO pagos (deuda_id, fecha, monto, metodo, referencia)
                VALUES (d.id, pf - FLOOR(random() * 4)::int, pm, (enum_range(NULL::metodo_pago))[1 + FLOOR(random() * 4)::int], 'REF' || LPAD(r::text, 5, '0'));
            END IF;
        END LOOP;

        -- Una de cada cuatro deudas con más de 60 días acuerda un plan; no todos lo siguen
        SELECT saldo INTO s FROM saldos WHERE deuda_id = d.id;
        IF s > 200 AND d.vence < CURRENT_DATE - 60 AND random() < 0.25 THEN
            pl := crear_plan(d.id, 4, 'quincenal', d.vence + 60, d.vence + 50);
            FOR q IN SELECT * FROM cuotas WHERE plan_id = pl AND vence <= CURRENT_DATE ORDER BY numero LOOP
                EXIT WHEN random() < 0.25;
                r := r + 1;
                INSERT INTO pagos (deuda_id, fecha, monto, metodo, referencia) VALUES (d.id, q.vence, q.monto, 'domiciliacion', 'REF' || LPAD(r::text, 5, '0'));
            END LOOP;
        END IF;
    END LOOP;
END $$;

SELECT generar_alertas() AS alertas_creadas;
