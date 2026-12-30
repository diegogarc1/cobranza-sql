# Cobranza SQL

Base de datos en PostgreSQL para un centro de cobranza: deudas, pagos, promesas, planes a plazos, alertas y desempeño de los agentes. Todos los datos son inventados.

## Qué resuelve

- **Qué se debe y desde cuándo:** cartera vencida por tramos de 30, 60 y 90 días.
- **Quién cumple:** cada promesa de pago queda como cumplida, rota o pendiente según los pagos reales.
- **Planes a plazos:** divide el saldo en cuotas con fecha y detecta atrasos.
- **Desempeño:** recuperación, contacto y promesas cumplidas por agente.
- **Control:** rechaza pagos por más del saldo, incluso si llegan dos a la vez, y guarda quién cambió qué.

```mermaid
erDiagram
    clientes ||--o{ deudas : tiene
    agentes ||--o{ deudas : lleva
    agentes ||--o{ interacciones : hace
    deudas ||--o{ interacciones : recibe
    deudas ||--o{ pagos : recibe
    deudas ||--o{ planes_pago : acuerda
    planes_pago ||--|{ cuotas : "se divide en"
    deudas ||--o{ alertas : genera
```

## Pruébala

Con PostgreSQL 17, desde esta carpeta:

```
createdb cobranza
psql -d cobranza -f instalar.sql
psql -d cobranza -f pruebas/pruebas.sql
psql -d cobranza -f consultas/analisis.sql
```

`pruebas.sql` revisa 23 reglas y deshace lo que crea. `analisis.sql` responde seis preguntas de negocio, por ejemplo a quién llamar primero hoy.

```
 tramo | deudas |   saldo   | porcentaje
-------+--------+-----------+------------
 1-30  |     36 | 279533.10 |       23.0
 31-60 |     36 | 298988.25 |       24.7
 61-90 |     35 | 292037.58 |       24.1
 90+   |     54 | 342256.13 |       28.2
```

## Qué cambió desde la primera versión

La primera la hice en MySQL en 2025, como proyecto de un curso. Al revisarla encontré errores que valía la pena entender:

| Antes | Ahora |
|---|---|
| Lo recaudado por agente repetía cada pago una vez por cada llamada; con estos datos daría casi el triple | Pagos y llamadas se suman por separado, y una prueba comprueba que cuadre |
| Una variable se llamaba igual que su columna, así que los días de mora salían siempre en cero | El cálculo es una función de una línea, con prueba |
| El saldo se guardaba y podía quedar negativo | El saldo se calcula con los pagos y no puede bajar de cero |
| Los planes duraban lo mismo sin importar el saldo | Las cuotas suman el saldo exacto, al centavo |
| Las alertas nacían solo al modificar una deuda y se repetían | Se generan por día, sin duplicados |
| La auditoría no guardaba qué cambió | Guarda el antes, el después y el usuario |

## Límites

El interés es simple y sirve como estimación, no como cálculo legal. Si dos promesas se traslapan, un mismo pago puede contar para ambas.

Esta versión la rehíce con ayuda de [Claude Code](https://claude.com/claude-code).
