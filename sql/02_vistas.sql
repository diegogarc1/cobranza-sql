-- 2. Cálculos y vistas para consultar la operación.
SET search_path = cobranza;

CREATE FUNCTION dias_mora(vence DATE, corte DATE DEFAULT CURRENT_DATE) RETURNS INT
LANGUAGE sql IMMUTABLE AS $$ SELECT GREATEST(corte - vence, 0) $$;

CREATE FUNCTION tramo_mora(dias INT) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN dias <= 0 THEN 'al corriente' WHEN dias <= 30 THEN '1-30'
                WHEN dias <= 60 THEN '31-60'       WHEN dias <= 90 THEN '61-90' ELSE '90+' END
$$;

-- Saldo de cada deuda. Todo lo demás parte de aquí.
CREATE VIEW saldos AS
SELECT d.id AS deuda_id, d.monto_original,
       COALESCE(p.pagado, 0)                    AS pagado,
       d.monto_original - COALESCE(p.pagado, 0) AS saldo,
       p.ultimo_pago
FROM deudas d
LEFT JOIN (SELECT deuda_id, SUM(monto) AS pagado, MAX(fecha) AS ultimo_pago FROM pagos GROUP BY deuda_id) p
       ON p.deuda_id = d.id;

-- Deudas vencidas con saldo. Interés simple anual sobre el saldo de hoy: es una estimación, no un cálculo legal.
CREATE VIEW cartera_vencida AS
SELECT d.id AS deuda_id, c.nombre || ' ' || c.apellido AS cliente, d.tipo, d.vence,
       m.dias AS dias_mora, tramo_mora(m.dias) AS tramo, s.saldo,
       ROUND(s.saldo * d.tasa_anual / 100 * m.dias / 365, 2)           AS interes_estimado,
       s.saldo + ROUND(s.saldo * d.tasa_anual / 100 * m.dias / 365, 2) AS total_estimado,
       s.ultimo_pago, a.nombre || ' ' || a.apellido AS agente
FROM deudas d
JOIN saldos s   ON s.deuda_id = d.id
JOIN clientes c ON c.id = d.cliente_id
LEFT JOIN agentes a ON a.id = d.agente_id
CROSS JOIN LATERAL (SELECT dias_mora(d.vence) AS dias) m
WHERE s.saldo > 0 AND d.vence < CURRENT_DATE;

CREATE VIEW antiguedad_cartera AS
SELECT tramo, COUNT(*) AS deudas, SUM(saldo) AS saldo,
       ROUND(100 * SUM(saldo) / SUM(SUM(saldo)) OVER (), 1) AS porcentaje
FROM cartera_vencida GROUP BY tramo ORDER BY MIN(dias_mora);

-- Una promesa se cumple si, entre que se hizo y su fecha, entró al menos lo prometido.
CREATE VIEW promesas AS
SELECT i.id AS interaccion_id, i.deuda_id, i.agente_id, i.cuando::date AS hecha_el,
       i.promesa_fecha, i.promesa_monto, p.pagado,
       CASE WHEN p.pagado >= i.promesa_monto THEN 'cumplida'
            WHEN i.promesa_fecha < CURRENT_DATE THEN 'rota' ELSE 'pendiente' END AS estado
FROM interacciones i
CROSS JOIN LATERAL (SELECT COALESCE(SUM(monto), 0) AS pagado FROM pagos
                    WHERE deuda_id = i.deuda_id AND fecha BETWEEN i.cuando::date AND i.promesa_fecha) p
WHERE i.resultado = 'promesa';

-- Cada fuente se resume por separado antes de unirla. Unir pagos con interacciones
-- directamente repetiría cada pago una vez por cada llamada.
CREATE VIEW efectividad_agentes AS
WITH gestion AS (
    SELECT agente_id, COUNT(*) AS gestiones, COUNT(*) FILTER (WHERE resultado <> 'no_contactado') AS contactos
    FROM interacciones GROUP BY agente_id
), casos AS (
    SELECT d.agente_id, COUNT(*) AS deudas, COUNT(*) FILTER (WHERE s.saldo = 0) AS liquidadas,
           SUM(s.pagado) AS recaudado, SUM(d.monto_original) AS asignado
    FROM deudas d JOIN saldos s ON s.deuda_id = d.id GROUP BY d.agente_id
), prom AS (
    SELECT agente_id, COUNT(*) FILTER (WHERE estado = 'cumplida') AS cumplidas,
           COUNT(*) FILTER (WHERE estado <> 'pendiente') AS cerradas
    FROM promesas GROUP BY agente_id
)
SELECT a.id AS agente_id, a.nombre || ' ' || a.apellido AS agente,
       COALESCE(c.deudas, 0) AS deudas, COALESCE(c.liquidadas, 0) AS liquidadas,
       COALESCE(c.recaudado, 0) AS recaudado,
       ROUND(100 * c.recaudado / NULLIF(c.asignado, 0), 1)         AS pct_recuperado,
       COALESCE(g.gestiones, 0) AS gestiones,
       ROUND(100.0 * g.contactos / NULLIF(g.gestiones, 0), 1)      AS pct_contacto,
       ROUND(100.0 * p.cumplidas / NULLIF(p.cerradas, 0), 1)       AS pct_promesas_cumplidas
FROM agentes a
LEFT JOIN casos c   ON c.agente_id = a.id
LEFT JOIN gestion g ON g.agente_id = a.id
LEFT JOIN prom p    ON p.agente_id = a.id;

-- Compara lo que ya debía estar pagado según el calendario con lo que entró desde que existe el plan.
CREATE VIEW avance_planes AS
SELECT pl.id AS plan_id, pl.deuda_id, pl.frecuencia, pl.estado, q.cuotas, q.cuotas_vencidas, q.total,
       q.exigible, p.pagado, GREATEST(q.exigible - p.pagado, 0) AS atraso, q.proxima_cuota
FROM planes_pago pl
CROSS JOIN LATERAL (SELECT COUNT(*) AS cuotas, SUM(monto) AS total,
                           COUNT(*) FILTER (WHERE vence < CURRENT_DATE) AS cuotas_vencidas,
                           COALESCE(SUM(monto) FILTER (WHERE vence < CURRENT_DATE), 0) AS exigible,
                           MIN(vence) FILTER (WHERE vence >= CURRENT_DATE) AS proxima_cuota
                    FROM cuotas WHERE plan_id = pl.id) q
CROSS JOIN LATERAL (SELECT COALESCE(SUM(monto), 0) AS pagado FROM pagos
                    WHERE deuda_id = pl.deuda_id AND fecha >= pl.creado_el) p;

CREATE VIEW alertas_pendientes AS
SELECT al.id AS alerta_id, al.tipo, al.detalle, al.creada_el, al.deuda_id,
       c.nombre || ' ' || c.apellido AS cliente, s.saldo, a.nombre || ' ' || a.apellido AS agente
FROM alertas al
JOIN deudas d   ON d.id = al.deuda_id
JOIN saldos s   ON s.deuda_id = d.id
JOIN clientes c ON c.id = d.cliente_id
LEFT JOIN agentes a ON a.id = d.agente_id
WHERE al.vista_en IS NULL AND s.saldo > 0;
