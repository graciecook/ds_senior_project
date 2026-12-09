-- First warehouse load from the verified sample staging table.
-- Run in BigQuery Studio with project difficult-run-water-quality selected.
-- These CREATE TABLE IF NOT EXISTS statements do not reload existing tables.
-- Never use this script to refresh historical data; future loads append a
-- schema-matched batch to observation_versions.

CREATE TABLE IF NOT EXISTS `difficult-run-water-quality.difficult_run.dim_station` AS
SELECT
  CONCAT('USGS:', monitoring_location_id) AS station_key,
  'USGS' AS source_system,
  monitoring_location_id AS source_station_id,
  CASE monitoring_location_id
    WHEN 'USGS-01645704' THEN 'Difficult Run above Fox Lake near Fairfax, Virginia'
    WHEN 'USGS-01645762' THEN 'South Fork Little Difficult Run above mouth near Vienna, Virginia'
    WHEN 'USGS-01646000' THEN 'Difficult Run near Great Falls, Virginia'
    WHEN 'USGS-385536077204401' THEN 'Glade Recreation Area at Reston, Virginia'
    WHEN 'USGS-385655077112201' THEN 'Churchill Road Park at McLean, Virginia'
  END AS station_name,
  IF(COUNTIF(parameter_code = '00045') > 0, 'rainfall', 'stream') AS station_type,
  CAST(NULL AS FLOAT64) AS latitude,
  CAST(NULL AS FLOAT64) AS longitude
FROM `difficult-run-water-quality.difficult_run.stg_usgs_observations`
GROUP BY monitoring_location_id;

CREATE TABLE IF NOT EXISTS `difficult-run-water-quality.difficult_run.dim_parameter` AS
SELECT DISTINCT
  CONCAT('USGS:', parameter_code) AS parameter_key,
  'USGS' AS source_system,
  parameter_code AS source_parameter_code,
  CASE parameter_code
    WHEN '00060' THEN 'streamflow'
    WHEN '00010' THEN 'temperature'
    WHEN '00095' THEN 'specific_conductance'
    WHEN '00300' THEN 'dissolved_oxygen'
    WHEN '00400' THEN 'ph'
    WHEN '63680' THEN 'turbidity'
    WHEN '99133' THEN 'nitrate_plus_nitrite'
    WHEN '00045' THEN 'rainfall'
  END AS parameter_name,
  CASE parameter_code
    WHEN '00060' THEN 'streamflow'
    WHEN '00045' THEN 'rainfall'
    ELSE 'water_quality'
  END AS category
FROM `difficult-run-water-quality.difficult_run.stg_usgs_observations`;

CREATE TABLE IF NOT EXISTS `difficult-run-water-quality.difficult_run.observation_versions` AS
SELECT
  'USGS' AS source_system,
  s.time_series_id AS source_time_series_id,
  s.time AS observed_at_utc,
  st.station_key,
  p.parameter_key,
  s.statistic_id,
  s.value AS value_numeric,
  s.unit_of_measure,
  s.approval_status,
  s.qualifier,
  s.last_modified AS source_last_modified_at_utc,
  s.source_file,
  'sample_2026-09-01_to_2026-09-02' AS load_batch_id,
  CURRENT_TIMESTAMP() AS loaded_at_utc
FROM `difficult-run-water-quality.difficult_run.stg_usgs_observations` AS s
LEFT JOIN `difficult-run-water-quality.difficult_run.dim_station` AS st
  ON st.source_system = 'USGS'
  AND st.source_station_id = s.monitoring_location_id
LEFT JOIN `difficult-run-water-quality.difficult_run.dim_parameter` AS p
  ON p.source_system = 'USGS'
  AND p.source_parameter_code = s.parameter_code;

CREATE OR REPLACE VIEW `difficult-run-water-quality.difficult_run.fact_observation_current` AS
SELECT *
FROM `difficult-run-water-quality.difficult_run.observation_versions`
QUALIFY ROW_NUMBER() OVER (
  PARTITION BY source_system, source_time_series_id, observed_at_utc
  ORDER BY source_last_modified_at_utc DESC NULLS LAST,
           loaded_at_utc DESC,
           load_batch_id DESC,
           source_file DESC
) = 1;

-- Verification: expected stations=5, parameters=7, versions=2708,
-- current_observations=2708, unresolved_keys=0, duplicate_current_keys=0.
SELECT
  (SELECT COUNT(*) FROM `difficult-run-water-quality.difficult_run.dim_station`) AS stations,
  (SELECT COUNT(*) FROM `difficult-run-water-quality.difficult_run.dim_parameter`) AS parameters,
  (SELECT COUNT(*) FROM `difficult-run-water-quality.difficult_run.observation_versions`) AS versions,
  (SELECT COUNT(*) FROM `difficult-run-water-quality.difficult_run.fact_observation_current`) AS current_observations,
  (SELECT COUNT(*)
   FROM `difficult-run-water-quality.difficult_run.observation_versions`
   WHERE station_key IS NULL OR parameter_key IS NULL) AS unresolved_keys,
  (SELECT COUNT(*) - COUNT(DISTINCT CONCAT(
      source_system, '|', source_time_series_id, '|', CAST(observed_at_utc AS STRING)))
   FROM `difficult-run-water-quality.difficult_run.fact_observation_current`) AS duplicate_current_keys;
