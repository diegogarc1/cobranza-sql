-- Preguntas que se haría quien dirige la cobranza.
SET client_encoding = 'UTF8';
SET search_path = cobranza;

\echo '1. ¿Qué tan vieja es la cartera vencida?'
SELECT * FROM antiguedad_cartera;

\echo '2. ¿Quién recupera más, y a quién le cumplen las promesas?'
SELECT RANK() OVER (ORDER BY pct_recuperado DESC NULLS LAST) AS lugar, agente, deudas, liquidadas, recaudado, pct_recuperado, pct_contacto, pct_promesas_cumplidas
FROM efectividad_agentes ORDER BY lugar;

\echo '3. ¿A quién llamar primero hoy? (más saldo, sin plan activo y sin gestión en 7 días)'
SELECT v.deuda_id, v.cliente, v.saldo, v.dias_mora, v.agente
FROM cartera_vencida v
WHERE NOT EXISTS (SELECT 1 FROM planes_pago p WHERE p.deuda_id = v.deuda_id AND p.estado = 'activo')
  AND NOT EXISTS (SELECT 1 FROM interacciones i WHERE i.deuda_id = v.deuda_id AND i.cuando >= CURRENT_DATE - 7)
ORDER BY v.saldo DESC LIMIT 10;

\echo '4. ¿Qué canal consigue más contacto y más promesas?'
SELECT canal, COUNT(*) AS gestiones,
       ROUND(100.0 * COUNT(*) FILTER (WHERE resultado <> 'no_contactado') / COUNT(*), 1) AS pct_contacto,
       ROUND(100.0 * COUNT(*) FILTER (WHERE resultado = 'promesa') / COUNT(*), 1)        AS pct_promesa
FROM interacciones GROUP BY canal ORDER BY pct_contacto DESC;

\echo '5. ¿Cuántas deudas concentran el 80% del saldo vencido?'
WITH o AS (
    SELECT saldo, SUM(saldo) OVER (ORDER BY saldo DESC, deuda_id) - saldo AS antes, SUM(saldo) OVER () AS total FROM cartera_vencida
)
SELECT COUNT(*) FILTER (WHERE antes < total * 0.8) AS deudas_que_suman_80, COUNT(*) AS deudas_vencidas FROM o;

\echo '6. ¿Cuánto entró cada mes y cómo cambió?'
WITH m AS (SELECT date_trunc('month', fecha)::date AS mes, SUM(monto) AS cobrado FROM pagos GROUP BY 1)
SELECT to_char(mes, 'YYYY-MM') AS mes, cobrado, cobrado - LAG(cobrado) OVER (ORDER BY mes) AS cambio FROM m ORDER BY mes;
