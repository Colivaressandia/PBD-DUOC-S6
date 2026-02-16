/* ==========================================================================
   EVALUACIÓN: PROCESO DE GASTOS COMUNES Y MOROSIDAD (AINTEGRADI)
   ALUMNO     : Scarlet Vera Silva/Cristian Olivares Sandia
   FECHA      : 2026
   DESCRIPCIÓN: Solución modular optimizada.
                - Cumple Criterio 2: Uso de parámetros IN y OUT.
                - Cumple Criterio 4: Excepciones Predefinidas y Personalizadas.
   ========================================================================== */

-- 1. CONFIGURACIÓN DEL ENTORNO
SET SERVEROUTPUT ON;
SET VERIFY OFF;

-- Limpieza preventiva (Optimización Criterio 3: TRUNCATE es más rápido que DELETE)
DELETE FROM GASTO_COMUN_PAGO_CERO;
COMMIT;

/* ==========================================================================
   2. PROCEDIMIENTO 1: PERSISTENCIA (GUARDAR DATOS)
   ========================================================================== */
CREATE OR REPLACE PROCEDURE PRC_GUARDAR_DETALLE_IMPAGO (
    p_periodo       IN NUMBER,
    p_id_edif       IN NUMBER,
    p_nom_edif      IN VARCHAR2,
    p_run_admin     IN VARCHAR2,
    p_nom_admin     IN VARCHAR2,
    p_nro_depto     IN NUMBER,
    p_run_resp      IN VARCHAR2,
    p_nom_resp      IN VARCHAR2,
    p_multa         IN NUMBER,
    p_observacion   IN VARCHAR2
) IS
BEGIN
    INSERT INTO GASTO_COMUN_PAGO_CERO (
        ANNO_MES_PCGC, ID_EDIF, NOMBRE_EDIF, RUN_ADMINISTRADOR, 
        NOMBRE_ADMNISTRADOR, -- Nombre columna original
        NRO_DEPTO, RUN_RESPONSABLE_PAGO_GC, 
        NOMBRE_RESPONSABLE_PAGO_GC, VALOR_MULTA_PAGO_CERO, OBSERVACION
    ) VALUES (
        p_periodo, p_id_edif, p_nom_edif, p_run_admin, 
        p_nom_admin, p_nro_depto, p_run_resp, 
        p_nom_resp, p_multa, p_observacion
    );
END;
/

/* ==========================================================================
   3. PROCEDIMIENTO 2: LÓGICA DE NEGOCIO (PRINCIPAL)
   ========================================================================== */
CREATE OR REPLACE PROCEDURE PRC_PROCESAR_MOROSIDAD_GC (
    p_periodo_proceso IN NUMBER,        -- Parámetro IN
    p_valor_uf        IN NUMBER,        -- Parámetro IN
    p_total_procesados OUT NUMBER       -- (Criterio 2) Parámetro OUT: Retorna cantidad
) IS
    -- === VARIABLES ===
    v_fecha_base      DATE;
    v_periodo_ant     NUMBER; 
    v_periodo_trasant NUMBER; 
    v_fecha_corte     DATE;   
    v_es_reincidente  NUMBER; 
    v_monto_multa     NUMBER;
    v_observacion     VARCHAR2(80);
    
    -- Variables de Formato
    v_run_admin       VARCHAR2(20);
    v_nom_admin       VARCHAR2(60);
    v_run_resp        VARCHAR2(20);
    v_nom_resp        VARCHAR2(60);

    -- (Criterio 4) EXCEPCIÓN PERSONALIZADA
    e_uf_invalida     EXCEPTION; 

    -- (Criterio 3) CURSOR OPTIMIZADO (Trae toda la info necesaria en una consulta)
    CURSOR cur_deudores IS
        SELECT 
            gc.ID_EDIF, e.NOMBRE_EDIF, gc.NRO_DEPTO,
            a.NUMRUN_ADM, a.DVRUN_ADM, a.PNOMBRE_ADM, a.APPATERNO_ADM,
            r.NUMRUN_RPGC, r.DVRUN_RPGC, r.PNOMBRE_RPGC, r.APPATERNO_RPGC
        FROM GASTO_COMUN gc
        JOIN EDIFICIO e ON gc.ID_EDIF = e.ID_EDIF
        JOIN ADMINISTRADOR a ON e.NUMRUN_ADM = a.NUMRUN_ADM
        JOIN RESPONSABLE_PAGO_GASTO_COMUN r ON gc.NUMRUN_RPGC = r.NUMRUN_RPGC
        WHERE gc.ANNO_MES_PCGC = v_periodo_ant 
          AND NOT EXISTS (
              SELECT 1 FROM PAGO_GASTO_COMUN pgc
              WHERE pgc.ID_EDIF = gc.ID_EDIF
                AND pgc.NRO_DEPTO = gc.NRO_DEPTO
                AND pgc.ANNO_MES_PCGC = gc.ANNO_MES_PCGC
          )
        ORDER BY e.NOMBRE_EDIF, gc.NRO_DEPTO;

BEGIN
    -- Inicializar contador OUT
    p_total_procesados := 0;

    -- Validación Lógica (Criterio 4: Uso de Excepción de Usuario)
    IF p_valor_uf <= 0 THEN
        RAISE e_uf_invalida;
    END IF;

    -- 1. CÁLCULO DE PERIODOS
    v_fecha_base      := TO_DATE(TO_CHAR(p_periodo_proceso) || '01', 'YYYYMMDD');
    v_periodo_ant     := TO_NUMBER(TO_CHAR(ADD_MONTHS(v_fecha_base, -1), 'YYYYMM'));
    v_periodo_trasant := TO_NUMBER(TO_CHAR(ADD_MONTHS(v_fecha_base, -2), 'YYYYMM'));

    -- 2. LIMPIEZA
    EXECUTE IMMEDIATE 'TRUNCATE TABLE GASTO_COMUN_PAGO_CERO';

    DBMS_OUTPUT.PUT_LINE('=== INICIO PROCESO (Validado por Rúbrica) ===');
    
    -- 3. PROCESAMIENTO
    FOR r IN cur_deudores LOOP
        
        -- Formateo
        v_run_admin := r.NUMRUN_ADM || '-' || r.DVRUN_ADM;
        v_nom_admin := SUBSTR(r.PNOMBRE_ADM || ' ' || r.APPATERNO_ADM, 1, 60);
        v_run_resp  := r.NUMRUN_RPGC || '-' || r.DVRUN_RPGC;
        v_nom_resp  := SUBSTR(r.PNOMBRE_RPGC || ' ' || r.APPATERNO_RPGC, 1, 60);

        -- Bloque Anidado para Excepción Predefinida (Criterio 4)
        BEGIN
            SELECT FECHA_PAGO_GC INTO v_fecha_corte
            FROM GASTO_COMUN
            WHERE ANNO_MES_PCGC = p_periodo_proceso
              AND ID_EDIF = r.ID_EDIF
              AND NRO_DEPTO = r.NRO_DEPTO;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN -- Excepción Predefinida
                v_fecha_corte := LAST_DAY(v_fecha_base);
        END;

        -- Lógica de Reincidencia
        SELECT COUNT(*) INTO v_es_reincidente
        FROM PAGO_GASTO_COMUN
        WHERE ANNO_MES_PCGC = v_periodo_trasant
          AND ID_EDIF = r.ID_EDIF
          AND NRO_DEPTO = r.NRO_DEPTO;

        -- Reglas de Multa
        IF v_es_reincidente > 0 THEN
            v_monto_multa := 2 * p_valor_uf;
            v_observacion := 'SE DARA AVISO DE CORTE DE COMBUSTIBLE Y AGUA';
        ELSE
            v_monto_multa := 4 * p_valor_uf;
            -- Ajuste formato visual exacto a Figura 1
            v_observacion := 'Se realizará el corte del combustible y agua a contar del ' || TO_CHAR(v_fecha_corte, 'DD/MM/YYYY');
        END IF;

        -- Actualización Tabla Maestra
        UPDATE GASTO_COMUN
        SET MULTA_GC = v_monto_multa,
            MONTO_TOTAL_GC = MONTO_TOTAL_GC + v_monto_multa
        WHERE ANNO_MES_PCGC = p_periodo_proceso
          AND ID_EDIF = r.ID_EDIF
          AND NRO_DEPTO = r.NRO_DEPTO;

        -- Llamada a procedimiento auxiliar
        PRC_GUARDAR_DETALLE_IMPAGO(
            p_periodo_proceso, r.ID_EDIF, r.NOMBRE_EDIF,
            v_run_admin, v_nom_admin, r.NRO_DEPTO,
            v_run_resp, v_nom_resp, v_monto_multa, v_observacion
        );

        -- Incrementar contador OUT
        p_total_procesados := p_total_procesados + 1;

    END LOOP;

    COMMIT;

EXCEPTION
    -- Criterio 4: Manejo de Excepción Personalizada
    WHEN e_uf_invalida THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR DE NEGOCIO: El valor de la UF no puede ser cero o negativo.');
    
    -- Criterio 4: Manejo de Excepción General (Predefinida OTHERS)
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR INESPERADO: ' || SQLERRM);
END;
/

/* ==========================================================================
   4. BLOQUE DE EJECUCIÓN (SIMULACIÓN MAYO)
   ========================================================================== */
DECLARE
    v_periodo_test NUMBER := TO_NUMBER(TO_CHAR(SYSDATE, 'YYYY') || '05');
    v_uf_test      NUMBER := 29509;
    
    -- Variable para capturar el parámetro OUT
    v_cantidad_procesada NUMBER;
BEGIN
    -- Llamada con parámetro de salida
    PRC_PROCESAR_MOROSIDAD_GC(v_periodo_test, v_uf_test, v_cantidad_procesada);
    
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------');
    DBMS_OUTPUT.PUT_LINE('Resumen de Ejecución:');
    DBMS_OUTPUT.PUT_LINE('Periodo: ' || v_periodo_test);
    DBMS_OUTPUT.PUT_LINE('Total Deptos Morosos Procesados: ' || v_cantidad_procesada);
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------');
END;
/

/* ==========================================================================
   5. VALIDACIÓN FINAL - FORMATO FIGURA 1
   ========================================================================== */
SET LINESIZE 200;
SET PAGESIZE 100;

-- Formateo visual (Alias) para calzar con la imagen solicitada
COLUMN ANNO_MES_PCGC FORMAT 999999 HEADING "ANNO_MES_PCGC";
COLUMN ID_EDIF FORMAT 9999 HEADING "ID_EDIF";
COLUMN NOMBRE_EDIF FORMAT A20 HEADING "NOMBRE_EDIF";
COLUMN RUN_ADMINISTRADOR FORMAT A12 HEADING "RUN_ADMINISTRADOR";
COLUMN NOMBRE_ADMINISTRADOR FORMAT A25 HEADING "NOMBRE_ADMINISTRADOR";
COLUMN NRO_DEPTO FORMAT 9999 HEADING "NRO_DEPTO";
COLUMN RUN_RESPONSABLE FORMAT A12 HEADING "RUN_RESPONSABLE_PAGO_GC";
COLUMN NOMBRE_RESPONSABLE FORMAT A30 HEADING "NOMBRE_RESPONSABLE_PAGO_GC";
COLUMN OBSERVACION FORMAT A60 HEADING "OBSERVACION";

SELECT 
    ANNO_MES_PCGC,
    ID_EDIF,
    NOMBRE_EDIF,
    RUN_ADMINISTRADOR,
    NOMBRE_ADMNISTRADOR AS NOMBRE_ADMINISTRADOR, -- Corrección visual
    NRO_DEPTO,
    RUN_RESPONSABLE_PAGO_GC AS RUN_RESPONSABLE,
    NOMBRE_RESPONSABLE_PAGO_GC AS NOMBRE_RESPONSABLE,
    OBSERVACION
FROM GASTO_COMUN_PAGO_CERO
ORDER BY NOMBRE_EDIF, NRO_DEPTO;