-- 1. Tablas y reglas básicas.
-- El saldo no se guarda: se calcula con los pagos (vista saldos). Así nunca se contradicen.

CREATE SCHEMA cobranza;
SET search_path = cobranza;

CREATE TYPE tipo_deuda  AS ENUM ('prestamo', 'tarjeta', 'hipoteca', 'servicio');
CREATE TYPE metodo_pago AS ENUM ('transferencia', 'tarjeta', 'efectivo', 'domiciliacion');
CREATE TYPE canal       AS ENUM ('llamada', 'whatsapp', 'sms', 'correo');
CREATE TYPE resultado   AS ENUM ('no_contactado', 'contacto', 'promesa', 'rechazo');
CREATE TYPE frecuencia  AS ENUM ('semanal', 'quincenal', 'mensual');
CREATE TYPE estado_plan AS ENUM ('activo', 'terminado', 'cancelado');

CREATE TABLE clientes (
    id        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre    TEXT NOT NULL,
    apellido  TEXT NOT NULL,
    telefono  TEXT UNIQUE,
    email     TEXT UNIQUE CHECK (email LIKE '%_@_%'),
    creado_en TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE agentes (
    id            INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre        TEXT NOT NULL,
    apellido      TEXT NOT NULL,
    email         TEXT NOT NULL UNIQUE,
    contratado_el DATE NOT NULL,
    activo        BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE deudas (
    id             INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cliente_id     INT NOT NULL REFERENCES clientes,
    agente_id      INT REFERENCES agentes,               -- quien lleva el caso
    tipo           tipo_deuda NOT NULL,
    monto_original NUMERIC(12,2) NOT NULL CHECK (monto_original > 0),
    tasa_anual     NUMERIC(5,2)  NOT NULL DEFAULT 0 CHECK (tasa_anual BETWEEN 0 AND 200),
    inicio         DATE NOT NULL,
    vence          DATE NOT NULL,
    CHECK (vence >= inicio)
);

CREATE TABLE pagos (
    id         INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deuda_id   INT NOT NULL REFERENCES deudas,
    fecha      DATE NOT NULL DEFAULT CURRENT_DATE,
    monto      NUMERIC(12,2) NOT NULL CHECK (monto > 0),
    metodo     metodo_pago NOT NULL,
    referencia TEXT NOT NULL UNIQUE                      -- evita registrar dos veces el mismo pago
);

CREATE TABLE interacciones (
    id            INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deuda_id      INT NOT NULL REFERENCES deudas,
    agente_id     INT NOT NULL REFERENCES agentes,
    cuando        TIMESTAMP NOT NULL DEFAULT LOCALTIMESTAMP,
    canal         canal NOT NULL,
    duracion_seg  INT CHECK (duracion_seg >= 0),
    resultado     resultado NOT NULL,
    promesa_fecha DATE,
    promesa_monto NUMERIC(12,2) CHECK (promesa_monto > 0),
    notas         TEXT,
    -- Una promesa siempre lleva fecha y monto; cualquier otro resultado, ninguno
    CHECK ((resultado = 'promesa') = (promesa_fecha IS NOT NULL AND promesa_monto IS NOT NULL)),
    CHECK (resultado = 'promesa' OR (promesa_fecha IS NULL AND promesa_monto IS NULL)),
    CHECK (promesa_fecha >= cuando::date)
);

CREATE TABLE planes_pago (
    id         INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deuda_id   INT NOT NULL REFERENCES deudas,
    frecuencia frecuencia NOT NULL,
    creado_el  DATE NOT NULL DEFAULT CURRENT_DATE,
    estado     estado_plan NOT NULL DEFAULT 'activo'
);

CREATE TABLE cuotas (
    plan_id INT NOT NULL REFERENCES planes_pago ON DELETE CASCADE,
    numero  INT NOT NULL CHECK (numero > 0),
    vence   DATE NOT NULL,
    monto   NUMERIC(12,2) NOT NULL CHECK (monto > 0),
    PRIMARY KEY (plan_id, numero)
);

CREATE TABLE alertas (
    id        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deuda_id  INT NOT NULL REFERENCES deudas,
    tipo      TEXT NOT NULL CHECK (tipo IN ('mora', 'cuota_atrasada', 'promesa_rota')),
    detalle   TEXT NOT NULL,
    creada_el DATE NOT NULL DEFAULT CURRENT_DATE,
    vista_en  TIMESTAMPTZ,
    UNIQUE (deuda_id, tipo, detalle)                     -- la misma alerta no se repite cada día
);

CREATE TABLE auditoria (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tabla       TEXT NOT NULL,
    registro_id INT NOT NULL,
    accion      TEXT NOT NULL,
    antes       JSONB,
    despues     JSONB,
    usuario     TEXT NOT NULL DEFAULT CURRENT_USER,
    cuando      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX ON deudas (cliente_id);
CREATE INDEX ON deudas (agente_id);
CREATE INDEX ON deudas (vence);
CREATE INDEX ON pagos (deuda_id, fecha);
CREATE INDEX ON interacciones (deuda_id, cuando);
CREATE INDEX ON interacciones (agente_id);
CREATE INDEX ON alertas (creada_el) WHERE vista_en IS NULL;
CREATE INDEX ON auditoria (tabla, registro_id);
-- Una deuda puede tener varios planes en su historia, pero solo uno activo
CREATE UNIQUE INDEX un_plan_activo ON planes_pago (deuda_id) WHERE estado = 'activo';
