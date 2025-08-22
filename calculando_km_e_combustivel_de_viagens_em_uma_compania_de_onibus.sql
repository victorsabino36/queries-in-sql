CREATE OR REPLACE VIEW "kmlporviagem" AS 
WITH
  Telemetria AS (
   SELECT
     ss.id
   , eq.prefixo
   , REPLACE(ss.unit_label, '-', '') placa_telemetria
   , ss.local_time
   , ss.odom
   , ss.driver_id
   , ss.can_can_total_used_fuel
   , ss.id_empresa
   FROM
     (... ss
   LEFT JOIN (
      SELECT
        nr_ordem prefixo
      , REPLACE(te_placa_veiculo, '-', '') placa_equipamento
      FROM
        ...
      WHERE (id_empresa = ...)
   )  eq ON (eq.placa_equipamento = REPLACE(ss.unit_label, '-', '')))
   WHERE ((ss.id_empresa = ...) AND (CAST(ss.local_time AS DATE) >= DATE('2025-04-01')))
) 
, Viagens AS (
   SELECT
     atividade
   , linha
   , REGEXP_REPLACE(veiculo, '^0+([0-9])', '\1') prefixo
   , motorista
   , tabela
   , iniciorealizado
   , fimrealizado
   , fimprogramado
   , kmrealizado
   , id_empresa
   FROM
    ...
   WHERE ((id_empresa = ...) AND (NOT (linha IN (...))) AND (CAST(iniciorealizado AS DATE) >= DATE('2025-04-01')))
) 
, DadosInicio AS (
   SELECT
     twp.id
   , v.atividade
   , v.linha
   , v.prefixo
   , v.iniciorealizado
   , twp.placa_telemetria
   , twp.local_time tempo_evento_inicio_mais_proximo
   , twp.odom odometro_selecionado_inicio
   , twp.driver_id
   , twp.can_can_total_used_fuel
   , ROW_NUMBER() OVER (PARTITION BY v.linha, v.iniciorealizado, v.prefixo ORDER BY ABS(DATE_DIFF('second', v.iniciorealizado, twp.local_time)) ASC, twp.local_time ASC) rn
   FROM
     (Viagens v
   LEFT JOIN Telemetria twp ON ((v.prefixo = twp.prefixo) AND (twp.local_time BETWEEN (v.iniciorealizado - INTERVAL  '20' MINUTE) AND (v.iniciorealizado + INTERVAL  '30' MINUTE))))
) 
, DadosFim AS (
   SELECT
     twp.id
   , v.atividade
   , v.linha
   , v.prefixo
   , v.fimrealizado
   , v.fimprogramado
   , COALESCE(v.fimrealizado, v.fimprogramado) fim_base
   , twp.placa_telemetria
   , twp.local_time tempo_evento_fim_mais_proximo
   , twp.odom odometro_selecionado_fim
   , twp.driver_id
   , twp.can_can_total_used_fuel
   , ROW_NUMBER() OVER (PARTITION BY v.linha, COALESCE(v.fimrealizado, v.fimprogramado), v.prefixo ORDER BY ABS(DATE_DIFF('second', COALESCE(v.fimrealizado, v.fimprogramado), twp.local_time)) ASC, twp.local_time ASC) rn
   FROM
     (Viagens v
   LEFT JOIN Telemetria twp ON ((v.prefixo = twp.prefixo) AND (twp.local_time BETWEEN (COALESCE(v.fimrealizado, v.fimprogramado) - INTERVAL  '20' MINUTE) AND (COALESCE(v.fimrealizado, v.fimprogramado) + INTERVAL  '30' MINUTE))))
) 
, km_linha_parte1 AS (
   SELECT
     CAST(v.iniciorealizado AS DATE) data
   , v.atividade
   , v.linha
   , v.prefixo veiculo
   , v.motorista
   , v.tabela
   , di.can_can_total_used_fuel combustivel_inicio
   , df.can_can_total_used_fuel combustivel_final
   , ((df.can_can_total_used_fuel - di.can_can_total_used_fuel) / 1000) comb
   , ((df.odometro_selecionado_fim - di.odometro_selecionado_inicio) / 1000) km
   , di.id id_sst_inicio
   , df.id id_sst_fim
   , v.iniciorealizado
   , v.kmrealizado as km_gps
   , di.tempo_evento_inicio_mais_proximo
   , di.odometro_selecionado_inicio odometer_inicio
   , v.fimrealizado
   , df.tempo_evento_fim_mais_proximo
   , df.odometro_selecionado_fim odometer_fim
   , DATE_DIFF('minute', di.tempo_evento_inicio_mais_proximo, df.tempo_evento_fim_mais_proximo) minutos_viagem
   , di.driver_id ssmotoristainicio
   , df.driver_id ssmotoristafim
   FROM
     ((Viagens v
   LEFT JOIN DadosInicio di ON ((v.linha = di.linha) AND (v.iniciorealizado = di.iniciorealizado) AND (v.prefixo = di.prefixo) AND (di.rn = 1)))
   LEFT JOIN DadosFim df ON ((v.linha = df.linha) AND (v.prefixo = df.prefixo) AND (COALESCE(v.fimrealizado, v.fimprogramado) = df.fim_base) AND (df.rn = 1)))
   ORDER BY v.iniciorealizado ASC
) 
, Calculo_Proporcao AS (
   SELECT
     kml.data
   , kml.veiculo
   , SUM(kml.km) total_km_dia
   , SUM (kml.km_gps) total_km_dia_gps
   FROM
     km_linha_parte1 kml
   GROUP BY kml.data, kml.veiculo
) 
, Dados_Transnet AS (
   SELECT
     data_consolidada
   , veiculo
   , km_transnet
   , combustivel_transnet
   , SUM(km_transnet) OVER (PARTITION BY veiculo ORDER BY data_consolidada ASC ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING) km_3dias_totais
   , SUM(combustivel_transnet) OVER (PARTITION BY veiculo ORDER BY data_consolidada ASC ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING) combustivel_3dias_totais
   , SUM(km_transnet) OVER (PARTITION BY veiculo ORDER BY data_consolidada ASC ROWS BETWEEN 1 PRECEDING AND CURRENT ROW) km_d_e_d_menos_1
   , SUM(combustivel_transnet) OVER (PARTITION BY veiculo ORDER BY data_consolidada ASC ROWS BETWEEN 1 PRECEDING AND CURRENT ROW) combustivel_d_e_d_menos_1
   , SUM(km_transnet) OVER (PARTITION BY veiculo ORDER BY data_consolidada ASC ROWS BETWEEN CURRENT ROW AND 1 FOLLOWING) km_d_e_d_mais_1
   , SUM(combustivel_transnet) OVER (PARTITION BY veiculo ORDER BY data_consolidada ASC ROWS BETWEEN CURRENT ROW AND 1 FOLLOWING) combustivel_d_e_d_mais_1
   FROM
     ...
   WHERE (km_transnet IS NOT NULL)
) 
, base AS (
   SELECT
     kml.data
   , kml.atividade
   , kml.linha
   , kml.veiculo
   , kml.motorista
   , kml.ssmotoristainicio
   , kml.ssmotoristafim
   , kml.tabela
   , kml.combustivel_inicio
   , kml.combustivel_final
   , kml.comb
   , kml.km
   , kml.km_gps
   , kml.id_sst_inicio
   , kml.id_sst_fim
   , kml.iniciorealizado
   , kml.tempo_evento_inicio_mais_proximo
   , kml.odometer_inicio
   , kml.fimrealizado
   , kml.tempo_evento_fim_mais_proximo
   , kml.odometer_fim
   , kml.minutos_viagem
   , ((kml.km / cp.total_km_dia) * dt.km_transnet) km_proporcional_transnet
   , ((kml.km_gps / cp.total_km_dia) * dt.km_transnet) km_proporcional_transnet_gps
   , ((kml.km / cp.total_km_dia) * dt.combustivel_transnet) combustivel_proporcional_transnet
   , ((kml.km_gps / cp.total_km_dia_gps) * dt.combustivel_transnet) combustivel_proporcional_transnet_gps
   , ((kml.km / cp.total_km_dia) * dt.km_d_e_d_menos_1) km_proporcional_d_e_d_menos_1
   , ((kml.km / cp.total_km_dia) * dt.combustivel_d_e_d_menos_1) combustivel_proporcional_d_e_d_menos_1
   , ((kml.km / cp.total_km_dia) * dt.km_d_e_d_mais_1) km_proporcional_d_e_d_mais_1
   , ((kml.km / cp.total_km_dia) * dt.combustivel_d_e_d_mais_1) combustivel_proporcional_d_e_d_mais_1
   , ((kml.km / cp.total_km_dia) * dt.km_3dias_totais) km_proporcional_3dias_totais
   , ((kml.km / cp.total_km_dia) * dt.combustivel_3dias_totais) combustivel_proporcional_3dias_totais
   FROM
     ((km_linha_parte1 kml
   LEFT JOIN Calculo_Proporcao cp ON ((kml.data = cp.data) AND (kml.veiculo = cp.veiculo)))
   LEFT JOIN Dados_Transnet dt ON ((kml.data = dt.data_consolidada) AND (kml.veiculo = dt.veiculo)))
   WHERE (date(kml.data) > date('2025-04-01'))
) 
, consulta AS (
   SELECT
     data
   , atividade
   , linha
   , veiculo
   , motorista
   , ssmotoristainicio
   , ssmotoristafim
   , tabela
   , combustivel_inicio
   , combustivel_final
   , comb
   , km
   , km_gps
   , id_sst_inicio
   , id_sst_fim
   , iniciorealizado
   , tempo_evento_inicio_mais_proximo
   , odometer_inicio
   , fimrealizado
   , tempo_evento_fim_mais_proximo
   , odometer_fim
   , minutos_viagem
   , km_proporcional_transnet
   , km_proporcional_d_e_d_menos_1
   , km_proporcional_d_e_d_mais_1
   , km_proporcional_3dias_totais
   , combustivel_proporcional_transnet
   , combustivel_proporcional_d_e_d_menos_1
   , combustivel_proporcional_d_e_d_mais_1
   , combustivel_proporcional_3dias_totais
   , combustivel_proporcional_transnet_gps
   , (CASE WHEN ((bs.km_proporcional_transnet = 0) OR is_nan(bs.km_proporcional_transnet) OR is_nan(bs.combustivel_proporcional_transnet)) THEN 0 ELSE (bs.km / (bs.km_proporcional_transnet / bs.combustivel_proporcional_transnet)) END) combustivel_dia
   , (CASE WHEN ((bs.km_proporcional_transnet_gps = 0) OR is_nan(bs.km_proporcional_transnet_gps) OR is_nan(bs.combustivel_proporcional_transnet_gps)) THEN 0 ELSE (bs.km_gps / (bs.km_proporcional_transnet_gps / bs.combustivel_proporcional_transnet_gps)) END) combustivel_dia_gps
   , (CASE WHEN ((bs.km_proporcional_d_e_d_menos_1 = 0) OR is_nan(bs.km_proporcional_d_e_d_menos_1) OR is_nan(bs.combustivel_proporcional_d_e_d_menos_1)) THEN 0 ELSE (bs.km / (bs.km_proporcional_d_e_d_menos_1 / bs.combustivel_proporcional_d_e_d_menos_1)) END) combustivel_dd_e_d_menos_1
   , (CASE WHEN ((bs.km_proporcional_d_e_d_mais_1 = 0) OR is_nan(bs.km_proporcional_d_e_d_mais_1) OR is_nan(bs.combustivel_proporcional_d_e_d_mais_1)) THEN 0 ELSE (bs.km / (bs.km_proporcional_d_e_d_mais_1 / bs.combustivel_proporcional_d_e_d_mais_1)) END) combustivel__d_e_d_mais_1
   , (CASE WHEN ((combustivel_proporcional_3dias_totais = 0) OR is_nan(combustivel_proporcional_3dias_totais) OR is_nan(bs.km_proporcional_3dias_totais)) THEN 0 ELSE (bs.km / (bs.km_proporcional_3dias_totais / combustivel_proporcional_3dias_totais)) END) combustivel__3dias_totais
   FROM
     base bs
) 
SELECT *
FROM
  consulta
