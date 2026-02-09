-- Declaración de Variables Bind para parámetro de año
VARIABLE v_anio_proceso NUMBER;

-- Asignación del año de proceso (ejecutar antes del bloque)
BEGIN
    :v_anio_proceso := EXTRACT(YEAR FROM SYSDATE) - 1;  -- Procesa el año anterior
END;
/

-- Bloque PL/SQL Anónimo Principal
DECLARE
    /* ==============================================
       DECLARACIÓN DE VARIABLES Y TIPOS DE DATOS
       ============================================== */
    
    -- Variables para control de ejecución
    v_total_registros      NUMBER := 0;
    v_contador_iteraciones NUMBER := 0;
    v_anio_proceso_local   NUMBER;
    
    -- Variables para cálculos
    v_aporte_sbif          NUMBER(10);
    v_porcentaje_aporte    NUMBER(2);
    v_monto_total          NUMBER(10);
    
    -- Variables para manejo de excepciones
    v_codigo_error         NUMBER;
    v_mensaje_error        VARCHAR2(4000);
    
    -- Excepción definida por el usuario
    ex_sin_datos EXCEPTION;
    PRAGMA EXCEPTION_INIT(ex_sin_datos, -20001);
    
    /* ==============================================
       TIPOS DE DATOS COMPUESTOS
       ============================================== */
    
    -- VARRAY para tipos de transacciones de tarjeta
    TYPE tipo_transacciones_t IS VARRAY(3) OF VARCHAR2(50);
    v_tipos_transacciones tipo_transacciones_t := tipo_transacciones_t(
        'Avance en Efectivo', 
        'Super Avance en Efectivo'
    );
    
    -- Registro PL/SQL para transacciones
    TYPE transaccion_reg IS RECORD (
        numrun            cliente.numrun%TYPE,
        dvrun             cliente.dvrun%TYPE,
        nro_tarjeta       tarjeta_cliente.nro_tarjeta%TYPE,
        nro_transaccion   transaccion_tarjeta_cliente.nro_transaccion%TYPE,
        fecha_transaccion transaccion_tarjeta_cliente.fecha_transaccion%TYPE,
        tipo_transaccion  tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
        monto_transaccion transaccion_tarjeta_cliente.monto_transaccion%TYPE,
        monto_total       transaccion_tarjeta_cliente.monto_total_transaccion%TYPE
    );
    
    -- Variable de registro
    v_transaccion transaccion_reg;
    
    /* ==============================================
       DECLARACIÓN DE CURSORES
       ============================================== */
    
    -- Cursor explícito sin parámetros para resumen mensual
    CURSOR c_resumen_mensual IS
        SELECT 
            TO_CHAR(ttc.fecha_transaccion, 'MMYYYY') AS mes_anno,
            ttt.nombre_tptran_tarjeta AS tipo_transaccion,
            SUM(ttc.monto_total_transaccion) AS monto_total_transacciones
        FROM transaccion_tarjeta_cliente ttc
        JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = :v_anio_proceso
          AND ttt.nombre_tptran_tarjeta IN ('Avance en Efectivo', 'Súper Avance en Efectivo')
        GROUP BY TO_CHAR(ttc.fecha_transaccion, 'MMYYYY'), ttt.nombre_tptran_tarjeta
        ORDER BY TO_CHAR(ttc.fecha_transaccion, 'MMYYYY'), ttt.nombre_tptran_tarjeta;
    
    -- Cursor explícito con parámetro para detalle de transacciones
    CURSOR c_detalle_transacciones(p_tipo_trans VARCHAR2) IS
        SELECT 
            c.numrun,
            c.dvrun,
            tc.nro_tarjeta,
            ttc.nro_transaccion,
            ttc.fecha_transaccion,
            ttt.nombre_tptran_tarjeta AS tipo_transaccion,
            ttc.monto_transaccion,
            ttc.monto_total_transaccion
        FROM cliente c
        JOIN tarjeta_cliente tc ON c.numrun = tc.numrun
        JOIN transaccion_tarjeta_cliente ttc ON tc.nro_tarjeta = ttc.nro_tarjeta
        JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = :v_anio_proceso
          AND ttt.nombre_tptran_tarjeta = p_tipo_trans
        ORDER BY ttc.fecha_transaccion, c.numrun;
    
    /* ==============================================
       PROCEDIMIENTOS Y FUNCIONES INTERNAS
       ============================================== */
    
    -- Función para calcular el aporte SBIF según tramo
    FUNCTION calcular_aporte_sbif(p_monto_total NUMBER) RETURN NUMBER IS
        v_porcentaje NUMBER(2);
        v_aporte     NUMBER(10);
    BEGIN
        -- Determinar el porcentaje según tramo
        SELECT porc_aporte_sbif 
        INTO v_porcentaje
        FROM tramo_aporte_sbif
        WHERE p_monto_total BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
        
        -- Calcular el aporte (redondeado a entero)
        v_aporte := ROUND(p_monto_total * v_porcentaje / 100);
        
        RETURN v_aporte;
        
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            -- Si no encuentra tramo, usar el porcentaje máximo (7%)
            v_aporte := ROUND(p_monto_total * 7 / 100);
            RETURN v_aporte;
    END calcular_aporte_sbif;

BEGIN
    /* ==============================================
       SECCIÓN 1: INICIALIZACIÓN Y VALIDACIONES
       ============================================== */
    
    -- Inicializar variables
    v_anio_proceso_local := :v_anio_proceso;
    v_contador_iteraciones := 0;
    
    DBMS_OUTPUT.PUT_LINE('==========================================');
    DBMS_OUTPUT.PUT_LINE('INICIANDO PROCESO PARA EL AÑO: ' || v_anio_proceso_local);
    DBMS_OUTPUT.PUT_LINE('==========================================');
    DBMS_OUTPUT.PUT_LINE('Fecha y hora de inicio: ' || TO_CHAR(SYSDATE, 'DD/MM/YYYY HH24:MI:SS'));
    
    -- Validar que existan datos para procesar
    SELECT COUNT(*)
    INTO v_total_registros
    FROM transaccion_tarjeta_cliente ttc
    JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_proceso_local
      AND ttt.nombre_tptran_tarjeta IN ('Avance en Efectivo', 'Súper Avance en Efectivo');
    
    IF v_total_registros = 0 THEN
        RAISE ex_sin_datos;
    END IF;
    
    DBMS_OUTPUT.PUT_LINE('Total de transacciones a procesar: ' || v_total_registros);
    
    /* ==============================================
       SECCIÓN 2: TRUNCAR TABLAS DESTINO
       ============================================== */
    
    DBMS_OUTPUT.PUT_LINE('Truncando tablas destino...');
    
    BEGIN
        EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
        DBMS_OUTPUT.PUT_LINE('  - Tabla DETALLE_APORTE_SBIF truncada correctamente');
    EXCEPTION
        WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('  - Error truncando DETALLE_APORTE_SBIF: ' || SQLERRM);
            RAISE;
    END;
    
    BEGIN
        EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';
        DBMS_OUTPUT.PUT_LINE('  - Tabla RESUMEN_APORTE_SBIF truncada correctamente');
    EXCEPTION
        WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('  - Error truncando RESUMEN_APORTE_SBIF: ' || SQLERRM);
            RAISE;
    END;
    
    /* ==============================================
       SECCIÓN 3: PROCESAR DETALLE DE TRANSACCIONES
       ============================================== */
    
    DBMS_OUTPUT.PUT_LINE('Procesando detalle de transacciones...');
    
    -- Procesar cada tipo de transacción usando el VARRAY
    FOR i IN 1..v_tipos_transacciones.COUNT LOOP
        DBMS_OUTPUT.PUT_LINE('  Procesando: ' || v_tipos_transacciones(i));
        
        -- Abrir cursor con parámetro
        OPEN c_detalle_transacciones(v_tipos_transacciones(i));
        
        LOOP
            FETCH c_detalle_transacciones INTO v_transaccion;
            EXIT WHEN c_detalle_transacciones%NOTFOUND;
            
            v_contador_iteraciones := v_contador_iteraciones + 1;
            
            -- Calcular aporte SBIF (no en el SELECT, según requerimiento)
            v_aporte_sbif := calcular_aporte_sbif(v_transaccion.monto_total);
            
            -- Insertar en tabla de detalle
            INSERT INTO DETALLE_APORTE_SBIF (
                numrun,
                dvrun,
                nro_tarjeta,
                nro_transaccion,
                fecha_transaccion,
                tipo_transaccion,
                monto_transaccion,
                aporte_sbif
            ) VALUES (
                v_transaccion.numrun,
                v_transaccion.dvrun,
                v_transaccion.nro_tarjeta,
                v_transaccion.nro_transaccion,
                v_transaccion.fecha_transaccion,
                v_transaccion.tipo_transaccion,
                v_transaccion.monto_transaccion,
                v_aporte_sbif
            );
            
            -- Mostrar progreso cada 100 registros
            IF MOD(v_contador_iteraciones, 100) = 0 THEN
                DBMS_OUTPUT.PUT_LINE('    Procesados: ' || v_contador_iteraciones || ' registros');
            END IF;
            
        END LOOP;
        
        CLOSE c_detalle_transacciones;
    END LOOP;
    
    /* ==============================================
       SECCIÓN 4: PROCESAR RESUMEN MENSUAL
       ============================================== */
    
    DBMS_OUTPUT.PUT_LINE('Procesando resumen mensual...');
    
    -- Variables para el cursor de resumen
    DECLARE
        v_mes_anno           VARCHAR2(6);
        v_tipo_trans         VARCHAR2(40);
        v_monto_total_trans  NUMBER(10);
        v_aporte_total       NUMBER(10);
    BEGIN
        -- Abrir cursor sin parámetros
        OPEN c_resumen_mensual;
        
        LOOP
            FETCH c_resumen_mensual INTO v_mes_anno, v_tipo_trans, v_monto_total_trans;
            EXIT WHEN c_resumen_mensual%NOTFOUND;
            
            -- Calcular aporte total para el mes/tipo
            v_aporte_total := calcular_aporte_sbif(v_monto_total_trans);
            
            -- Insertar en tabla de resumen
            INSERT INTO RESUMEN_APORTE_SBIF (
                mes_anno,
                tipo_transaccion,
                monto_total_transacciones,
                aporte_total_abif
            ) VALUES (
                v_mes_anno,
                v_tipo_trans,
                v_monto_total_trans,
                v_aporte_total
            );
            
        END LOOP;
        
        CLOSE c_resumen_mensual;
    END;
    
    /* ==============================================
       SECCIÓN 5: CONFIRMACIÓN Y VALIDACIÓN FINAL
       ============================================== */
    
    -- Verificar que se procesaron todos los registros
    IF v_contador_iteraciones = v_total_registros THEN
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('==========================================');
        DBMS_OUTPUT.PUT_LINE('PROCESO COMPLETADO EXITOSAMENTE');
        DBMS_OUTPUT.PUT_LINE('Total de iteraciones: ' || v_contador_iteraciones);
        DBMS_OUTPUT.PUT_LINE('Total de registros esperados: ' || v_total_registros);
        DBMS_OUTPUT.PUT_LINE('Transacción confirmada (COMMIT)');
        DBMS_OUTPUT.PUT_LINE('==========================================');
    ELSE
        DBMS_OUTPUT.PUT_LINE('==========================================');
        DBMS_OUTPUT.PUT_LINE('ADVERTENCIA: No se procesaron todos los registros');
        DBMS_OUTPUT.PUT_LINE('Iteraciones: ' || v_contador_iteraciones);
        DBMS_OUTPUT.PUT_LINE('Esperados: ' || v_total_registros);
        DBMS_OUTPUT.PUT_LINE('Se realizará ROLLBACK');
        DBMS_OUTPUT.PUT_LINE('==========================================');
        ROLLBACK;
        RAISE_APPLICATION_ERROR(-20002, 'No se procesaron todos los registros esperados');
    END IF;
    
    /* ==============================================
       SECCIÓN 6: INFORMACIÓN DE RESULTADOS
       ============================================== */
    
    -- Mostrar resumen de lo procesado
    DECLARE
        v_total_detalle NUMBER;
        v_total_resumen NUMBER;
    BEGIN
        SELECT COUNT(*) INTO v_total_detalle FROM DETALLE_APORTE_SBIF;
        SELECT COUNT(*) INTO v_total_resumen FROM RESUMEN_APORTE_SBIF;
        
        DBMS_OUTPUT.PUT_LINE('RESUMEN FINAL:');
        DBMS_OUTPUT.PUT_LINE('  - Registros en DETALLE_APORTE_SBIF: ' || v_total_detalle);
        DBMS_OUTPUT.PUT_LINE('  - Registros en RESUMEN_APORTE_SBIF: ' || v_total_resumen);
        DBMS_OUTPUT.PUT_LINE('  - Año procesado: ' || v_anio_proceso_local);
        DBMS_OUTPUT.PUT_LINE('  - Fecha y hora de término: ' || TO_CHAR(SYSDATE, 'DD/MM/YYYY HH24:MI:SS'));
    END;
    
EXCEPTION
    /* ==============================================
       SECCIÓN 7: MANEJO DE EXCEPCIONES
       ============================================== */
    
    -- Excepción definida por el usuario (sin datos para procesar)
    WHEN ex_sin_datos THEN
        DBMS_OUTPUT.PUT_LINE('ERROR: No hay transacciones para procesar en el año ' || v_anio_proceso_local);
        DBMS_OUTPUT.PUT_LINE('Código: -20001');
        DBMS_OUTPUT.PUT_LINE('Descripción: No se encontraron transacciones para el año especificado');
        ROLLBACK;
    
    -- Excepción no predefinida (OTHERS)
    WHEN OTHERS THEN
        v_codigo_error := SQLCODE;
        v_mensaje_error := SQLERRM;
        
        DBMS_OUTPUT.PUT_LINE('==========================================');
        DBMS_OUTPUT.PUT_LINE('ERROR INESPERADO EN EL PROCESO');
        DBMS_OUTPUT.PUT_LINE('Código de error: ' || v_codigo_error);
        DBMS_OUTPUT.PUT_LINE('Mensaje de error: ' || v_mensaje_error);
        DBMS_OUTPUT.PUT_LINE('Iteraciones completadas: ' || v_contador_iteraciones);
        DBMS_OUTPUT.PUT_LINE('==========================================');
        
        -- Realizar ROLLBACK en caso de error
        ROLLBACK;
        
        -- Relanzar la excepción para notificación externa
        RAISE_APPLICATION_ERROR(-20003, 
            'Error en proceso SBIF: ' || v_codigo_error || ' - ' || v_mensaje_error);
    
END;
/

/* ==============================================
   VERIFICACIÓN DE RESULTADOS
   ============================================== */

-- Consulta para verificar los resultados
PROMPT ==========================================
PROMPT VERIFICACIÓN DE RESULTADOS
PROMPT ==========================================

PROMPT 1. Total de registros en DETALLE_APORTE_SBIF:
SELECT COUNT(*) AS total_detalle FROM DETALLE_APORTE_SBIF;

PROMPT 2. Total de registros en RESUMEN_APORTE_SBIF:
SELECT COUNT(*) AS total_resumen FROM RESUMEN_APORTE_SBIF;

PROMPT 3. Muestra de 10 registros de DETALLE_APORTE_SBIF:
SELECT * FROM DETALLE_APORTE_SBIF WHERE ROWNUM <= 10 ORDER BY fecha_transaccion, numrun;

PROMPT 4. Resumen completo de RESUMEN_APORTE_SBIF:
SELECT * FROM RESUMEN_APORTE_SBIF ORDER BY mes_anno, tipo_transaccion;

PROMPT 5. Resumen por tipo de transacción:
SELECT 
    tipo_transaccion,
    COUNT(*) as cantidad,
    SUM(monto_transaccion) as monto_total,
    SUM(aporte_sbif) as aporte_total
FROM DETALLE_APORTE_SBIF 
GROUP BY tipo_transaccion 
ORDER BY tipo_transaccion;

/* ==============================================
   LIMPIAR VARIABLE BIND
   ============================================== */

UNDEFINE v_anio_proceso;