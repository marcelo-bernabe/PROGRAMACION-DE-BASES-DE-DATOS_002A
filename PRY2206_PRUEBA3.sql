--CASO 1--

--Trigger--
CREATE OR REPLACE TRIGGER trg_total_consumos
AFTER INSERT OR UPDATE OR DELETE ON consumo
FOR EACH ROW
BEGIN
    -- INSERT
    IF INSERTING THEN
        UPDATE total_consumos
        SET monto_consumos = NVL(monto_consumos,0) + :NEW.monto
        WHERE id_huesped = :NEW.id_huesped;
    -- UPDATE
    ELSIF UPDATING THEN
        UPDATE total_consumos
        SET monto_consumos = NVL(monto_consumos,0) 
                             - NVL(:OLD.monto,0)
                             + NVL(:NEW.monto,0)
        WHERE id_huesped = :NEW.id_huesped;
    -- DELETE
    ELSIF DELETING THEN
        UPDATE total_consumos
        SET monto_consumos = NVL(monto_consumos,0) - :OLD.monto
        WHERE id_huesped = :OLD.id_huesped;
    END IF;
END;
/
--- fin Trigger---

--Pruebas--

DECLARE
    v_id NUMBER;
BEGIN

    -- Obtener siguiente ID
    SELECT NVL(MAX(id_consumo),0) + 1
    INTO v_id
    FROM consumo;

    -- INSERT
    INSERT INTO consumo
    VALUES (v_id, 1587, 340006, 150);

    -- DELETE
    DELETE FROM consumo
    WHERE id_consumo = 11473;

    -- UPDATE
    UPDATE consumo
    SET monto = 95
    WHERE id_consumo = 10688;

    COMMIT;

END;
/
-- Fin pruebas -- 

--Fin CASO 1 --


--CASO 2--

--Creacion del paquete--
CREATE OR REPLACE PACKAGE pkg_tours IS

    FUNCTION fn_total_tours(p_id_huesped NUMBER)
    RETURN NUMBER;

    v_total_tours NUMBER;

END pkg_tours;
/
--Body del paquete--
CREATE OR REPLACE PACKAGE BODY pkg_tours IS

    FUNCTION fn_total_tours(p_id_huesped NUMBER)
    RETURN NUMBER IS
        v_total NUMBER := 0;
    BEGIN
        SELECT NVL(SUM(t.valor_tour * ht.num_personas),0)
        INTO v_total
        FROM huesped_tour ht
        JOIN tour t ON ht.id_tour = t.id_tour
        WHERE ht.id_huesped = p_id_huesped;

        v_total_tours := v_total;
        RETURN v_total;

    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RETURN 0;
    END;

--Funciones almacenadas--
CREATE OR REPLACE FUNCTION fn_agencia(p_id_huesped NUMBER)
RETURN VARCHAR2
IS
    v_agencia agencia.nom_agencia%TYPE;
BEGIN

    SELECT a.nom_agencia
    INTO v_agencia
    FROM huesped h
    JOIN agencia a ON h.id_agencia = a.id_agencia
    WHERE h.id_huesped = p_id_huesped;

    RETURN v_agencia;

EXCEPTION
    WHEN OTHERS THEN
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL,
                'FN_AGENCIA',
                SQLERRM);

        RETURN 'NO REGISTRA AGENCIA';
END;
/

CREATE OR REPLACE FUNCTION fn_consumos(p_id_huesped NUMBER)
RETURN NUMBER
IS
    v_consumos NUMBER := 0;
BEGIN

    SELECT NVL(monto_consumos,0)
    INTO v_consumos
    FROM total_consumos
    WHERE id_huesped = p_id_huesped;

    RETURN v_consumos;

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RETURN 0;
END;
/

--Procedimiento almacenado--
CREATE OR REPLACE PROCEDURE prc_cobranza
(
    p_fecha DATE,
    p_valor_dolar NUMBER
)
IS

CURSOR c_huespedes IS
SELECT h.id_huesped,
       h.appat_huesped || ' ' || h.apmat_huesped || ' ' || h.nom_huesped nombre,
       r.estadia,
       r.id_reserva
FROM huesped h
JOIN reserva r ON h.id_huesped = r.id_huesped
WHERE r.ingreso + r.estadia = p_fecha;

v_agencia VARCHAR2(50);
v_consumos NUMBER;
v_tours NUMBER;
v_alojamiento NUMBER;
v_subtotal NUMBER;
v_desc_agencia NUMBER := 0;
v_total NUMBER;

BEGIN

    DELETE FROM detalle_diario_huespedes;
    DELETE FROM reg_errores;

    FOR rec IN c_huespedes LOOP

        v_agencia := fn_agencia(rec.id_huesped);
        v_consumos := fn_consumos(rec.id_huesped);
        v_tours := pkg_tours.fn_total_tours(rec.id_huesped);

        SELECT SUM((hab.valor_habitacion + hab.valor_minibar) * rec.estadia)
        INTO v_alojamiento
        FROM detalle_reserva dr
        JOIN habitacion hab ON dr.id_habitacion = hab.id_habitacion
        WHERE dr.id_reserva = rec.id_reserva;

        v_subtotal := v_alojamiento + v_consumos + v_tours;

        IF v_agencia = 'Viajes Alberti' THEN
            v_desc_agencia := ROUND(v_subtotal * 0.12);
        END IF;

        v_total := ROUND((v_subtotal - v_desc_agencia) * p_valor_dolar);

        INSERT INTO detalle_diario_huespedes
        VALUES (
            rec.id_huesped,
            rec.nombre,
            v_agencia,
            ROUND(v_alojamiento * p_valor_dolar),
            ROUND(v_consumos * p_valor_dolar),
            ROUND(v_tours * p_valor_dolar),
            ROUND(v_subtotal * p_valor_dolar),
            0,
            ROUND(v_desc_agencia * p_valor_dolar),
            v_total
        );

    END LOOP;

    COMMIT;

END;
/