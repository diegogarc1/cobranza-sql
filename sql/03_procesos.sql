-- 3. Lo que hace la base por sí sola: cuidar los pagos, armar planes, avisar y dejar rastro.
SET search_path = cobranza;

-- Ningún pago puede superar el saldo. Bloquea la deuda mientras revisa: si llegan dos pagos
-- a la vez, el segundo espera y se compara con el saldo ya actualizado.
CREATE FUNCTION valida_pago() RETURNS trigger LANGUAGE plpgsql SET search_path = cobranza AS $$
DECLARE d deudas; libre NUMERIC;
BEGIN
    SELECT * INTO d FROM deudas WHERE id = NEW.deuda_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'La deuda % no existe', NEW.deuda_id USING ERRCODE = 'foreign_key_violation'; END IF;
    IF NEW.fecha > CURRENT_DATE OR NEW.fecha < d.inicio THEN
        RAISE EXCEPTION 'La fecha del pago (%) debe estar entre el inicio de la deuda y hoy', NEW.fecha USING ERRCODE = 'check_violation';
    END IF;
    SELECT d.monto_original - COALESCE(SUM(monto), 0) INTO libre FROM pagos WHERE deuda_id = d.id AND id <> NEW.id;
    IF NEW.monto > libre THEN
        RAISE EXCEPTION 'El pago de % supera el saldo de %', NEW.monto, libre USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER valida_pago BEFORE INSERT OR UPDATE ON pagos FOR EACH ROW EXECUTE FUNCTION valida_pago();

-- La otra forma de llegar a un saldo negativo: bajar el monto de la deuda por debajo de lo ya pagado.
CREATE FUNCTION valida_monto() RETURNS trigger LANGUAGE plpgsql SET search_path = cobranza AS $$
BEGIN
    IF NEW.monto_original < (SELECT COALESCE(SUM(monto), 0) FROM pagos WHERE deuda_id = NEW.id) THEN
        RAISE EXCEPTION 'La deuda % ya tiene pagos por más de %', NEW.id, NEW.monto_original USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER valida_monto BEFORE UPDATE OF monto_original ON deudas FOR EACH ROW EXECUTE FUNCTION valida_monto();

CREATE FUNCTION termina_plan() RETURNS trigger LANGUAGE plpgsql SET search_path = cobranza AS $$
BEGIN
    UPDATE planes_pago SET estado = 'terminado'
    WHERE deuda_id = NEW.deuda_id AND estado = 'activo'
      AND (SELECT saldo FROM saldos WHERE deuda_id = NEW.deuda_id) = 0;
    RETURN NULL;
END $$;
CREATE TRIGGER termina_plan AFTER INSERT OR UPDATE ON pagos FOR EACH ROW EXECUTE FUNCTION termina_plan();

-- Divide el saldo en cuotas con fecha. La última absorbe los centavos para que la suma sea exacta.
CREATE FUNCTION crear_plan(p_deuda INT, p_cuotas INT, p_frecuencia frecuencia, p_primera DATE, p_creado DATE DEFAULT CURRENT_DATE)
RETURNS INT LANGUAGE plpgsql SET search_path = cobranza AS $$
DECLARE v_saldo NUMERIC; v_base NUMERIC; v_plan INT; v_paso INTERVAL;
BEGIN
    PERFORM 1 FROM deudas WHERE id = p_deuda FOR UPDATE;
    SELECT saldo INTO v_saldo FROM saldos WHERE deuda_id = p_deuda;
    IF v_saldo IS NULL THEN RAISE EXCEPTION 'La deuda % no existe', p_deuda; END IF;
    IF v_saldo = 0 THEN RAISE EXCEPTION 'La deuda % ya está liquidada', p_deuda; END IF;
    IF p_cuotas NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'El plan debe tener entre 1 y 60 cuotas'; END IF;
    IF p_primera < p_creado THEN RAISE EXCEPTION 'La primera cuota no puede vencer antes de crear el plan'; END IF;
    v_base := TRUNC(v_saldo / p_cuotas, 2);
    IF v_base = 0 THEN RAISE EXCEPTION 'El saldo es muy pequeño para % cuotas', p_cuotas; END IF;
    v_paso := CASE p_frecuencia WHEN 'semanal' THEN INTERVAL '7 days' WHEN 'quincenal' THEN INTERVAL '15 days' ELSE INTERVAL '1 month' END;

    INSERT INTO planes_pago (deuda_id, frecuencia, creado_el) VALUES (p_deuda, p_frecuencia, p_creado) RETURNING id INTO v_plan;
    INSERT INTO cuotas (plan_id, numero, vence, monto)
    SELECT v_plan, n, (p_primera + (n - 1) * v_paso)::date,
           CASE WHEN n < p_cuotas THEN v_base ELSE v_saldo - v_base * (p_cuotas - 1) END
    FROM generate_series(1, p_cuotas) n;
    RETURN v_plan;
END $$;

-- Pensada para correr una vez al día. Repetirla no duplica alertas. Devuelve cuántas creó.
CREATE FUNCTION generar_alertas() RETURNS INT LANGUAGE plpgsql SET search_path = cobranza AS $$
DECLARE n INT;
BEGIN
    INSERT INTO alertas (deuda_id, tipo, detalle)
    SELECT deuda_id, 'mora', 'Entró al tramo ' || tramo FROM cartera_vencida
    UNION ALL
    SELECT deuda_id, 'cuota_atrasada', 'Plan ' || plan_id || ', cuota ' || cuotas_vencidas FROM avance_planes WHERE estado = 'activo' AND atraso > 0
    UNION ALL
    SELECT p.deuda_id, 'promesa_rota', 'Prometió $' || p.promesa_monto || ' para el ' || p.promesa_fecha
    FROM promesas p JOIN saldos s USING (deuda_id) WHERE p.estado = 'rota' AND s.saldo > 0
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- Guarda cómo estaba y cómo quedó cada registro, y quién lo cambió.
CREATE FUNCTION audita() RETURNS trigger LANGUAGE plpgsql SET search_path = cobranza AS $$
DECLARE a JSONB; b JSONB;
BEGIN
    IF TG_OP <> 'INSERT' THEN a := to_jsonb(OLD); END IF;
    IF TG_OP <> 'DELETE' THEN b := to_jsonb(NEW); END IF;
    IF a IS DISTINCT FROM b THEN
        INSERT INTO auditoria (tabla, registro_id, accion, antes, despues)
        VALUES (TG_TABLE_NAME, (COALESCE(b, a) ->> 'id')::int, TG_OP, a, b);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER audita AFTER UPDATE OR DELETE ON clientes    FOR EACH ROW EXECUTE FUNCTION audita();
CREATE TRIGGER audita AFTER UPDATE OR DELETE ON deudas      FOR EACH ROW EXECUTE FUNCTION audita();
CREATE TRIGGER audita AFTER UPDATE OR DELETE ON pagos       FOR EACH ROW EXECUTE FUNCTION audita();
CREATE TRIGGER audita AFTER UPDATE OR DELETE ON planes_pago FOR EACH ROW EXECUTE FUNCTION audita();
