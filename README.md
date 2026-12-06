# Merchant & Consumer Risk 360 Governance Lakehouse (Microsoft Fabric)

## Overview
An end-to-end enterprise data engineering, risk analytics, and data governance platform built on **Microsoft Fabric**. Using the **Yelp Open Dataset** (multi-GB nested JSON files) enriched with **100% synthetically generated** merchant PII and financial underwriting batches, this project implements a **Medallion Lakehouse Architecture** (Bronze → Silver → Gold), enforces **Data Warehouse security controls** (**DDM**, **CLS**, **RLS**), tracks **end-to-end lineage**, and delivers an interactive **Power BI Merchant Risk 360 Dashboard**.

> [!NOTE]
> **Educational & Non-Commercial Project:** This repository contains architecture documentation, code patterns, and synthetic data generators only. No raw Yelp dataset files or proprietary data are hosted in this repository.

---

## Architecture Diagram
<img width="763" height="633" alt="image" src="https://github.com/user-attachments/assets/329c97c3-e7da-4897-b646-912a3c769b9e" />



---
## Step-by-Step Implementation Walkthrough

### Phase 1: Workspace Setup & Cloud Ingestion (Bronze Layer)
1. **Workspace & Lakehouse Creation:**
   * Created Fabric workspace **`ws-merchant-risk-360`** and Lakehouse **`lh_merchant_risk`**.
2. **Cloud-Native `.tar` Ingestion (No Local Unpacking):**
   * Staged `yelp_dataset.tar` in cloud storage and unpacked it directly into OneLake **`Files/bronze/yelp_dataset.tar/`**, containing `business.json`, `checkin.json`, `review.json`, `tip.json`, and `user.json`.
   * *Engineering Note:* Avoided local extraction and browser upload timeouts by handling archive staging and extraction directly in the cloud/Fabric environment (`unpack_landing_data`).
  
<img width="1133" height="576" alt="image" src="https://github.com/user-attachments/assets/cfacc59d-f603-4989-8ca7-114d7f5fa09f" />

---

### Phase 2: Synthetic PII & Schema-Drift Generation (`nb_01_generate_synthetic_pii`)
Because the public dataset contains no sensitive PII or financial underwriting attributes, a Fabric Notebook was built to generate **100% synthetic** compliance records directly in OneLake (`Files/bronze/synthetic/`):
1. **Batch 1 (`merchant_compliance_batch1.json` — baseline schema):**
   * Nested `owner_profile` struct (`full_name`, `email`, `phone`, `ssn` — all randomly generated).
   * Nested `financials` struct (`merchant_ein`, `annual_revenue_est`, `credit_risk_band` — all synthetic).
2. **Batch 2 (`merchant_compliance_batch2.json` — schema drift):**
   * Added new nested fields (`kyc_status`, `aml_flags` array, and `pos_metadata` struct with `provider` and `terminal_count`) to simulate real-world upstream schema evolution.

---

### Phase 3: Bronze → Silver Normalization & Schema Evolution (`nb_02_bronze_to_silver`)
Built a PySpark notebook to parse, flatten, and normalize all raw JSONs into managed Delta tables inside `lh_merchant_risk`:
1. **`silver_business`:** Flattened nested `attributes` (e.g., `BusinessParking`, `RestaurantsTakeOut`), `hours.Monday`, and split `categories` into an array.
2. **`silver_checkin`:** Split comma-separated timestamp strings in `checkin.json` and used `F.explode()` + `F.to_timestamp()` to create one row per check-in event.
3. **`silver_review`:** Parsed multi-GB `review.json` and standardized `review_date` using `F.to_date(...)`.
4. **`silver_user`:** Parsed `user.json`, calculated `friend_count` from the `friends` list, and derived `is_elite` boolean flags.
5. **`silver_merchant_pii` (Schema Evolution):**
   * Loaded `merchant_compliance_batch1.json` with `mode("overwrite")`.
   * Appended `merchant_compliance_batch2.json` with `.option("mergeSchema", "true")`, automatically evolving the Delta table schema to include `kyc_status`, `aml_flags`, `pos_provider`, and `pos_terminal_count` without breaking historical records.

---

### Phase 4: Silver → Gold Risk Stratification (`nb_03_silver_to_gold`) & Orchestration
1. **Risk Scoring Logic:**
   * Aggregated `silver_review` to compare each business's recent 6-month average star rating against its historical average (`star_velocity_delta`).
   * Joined `silver_business`, review aggregations, and `silver_merchant_pii` on `business_id` and `state`.
   * Stratified merchants into four risk tiers:
     * **`CRITICAL`**: Closed businesses (`is_open = 0`) or `credit_risk_band = 'D_HIGH_RISK'`
     * **`HIGH`**: `star_velocity_delta <= -0.5`
     * **`MEDIUM`**: `star_velocity_delta <= -0.2`
     * **`LOW`**: All remaining active, stable merchants
   * Saved the output as **`gold_merchant_risk_360`**.
2. **Pipeline Orchestration (`pl_medallion_merchant_risk`):**
   * Chained `nb_01_generate_synthetic_pii` → `nb_02_bronze_to_silver` → `nb_03_silver_to_gold` in a Fabric Data Factory pipeline for automated end-to-end execution and lineage tracking.

<img width="1155" height="496" alt="image" src="https://github.com/user-attachments/assets/af2bd116-d44c-4aa8-a53a-c367164167d0" />

---

### Phase 5: Data Warehouse & Enterprise Governance (`wh_merchant_governance`)
1. **Warehouse Materialization:**
   * Created Fabric Data Warehouse **`wh_merchant_governance`** and loaded `dbo.merchant_risk_360` via cross-database CTAS:
     ```sql
     CREATE TABLE dbo.merchant_risk_360 AS
     SELECT * FROM lh_merchant_risk.dbo.gold_merchant_risk_360;
     ```
2. **Dynamic Data Masking (DDM):**
   * Applied `ALTER COLUMN ... ADD MASKED WITH (...)` on synthetic PII fields:
     * `owner_ssn`: `partial(0, "XXX-XX-", 4)`
     * `owner_email`: `email()`
     * `owner_phone`: `partial(3, "-XXX-", 4)`
3. **Column-Level Security (CLS):**
   * Created database role `Role_General_Analyst`, granted table `SELECT`, and applied `DENY SELECT` on sensitive synthetic financial columns (`annual_revenue_est`, `merchant_ein`, `credit_risk_band`).
4. **Row-Level Security (RLS):**
   * Created schema `Security` and mapping table `Security.AnalystTerritoryMap` (`UserEmail VARCHAR(256)`, `AssignedState VARCHAR(10)`).
   * Created inline table-valued predicate function `Security.fn_StatePredicate(@State)` with `SCHEMABINDING` matching `USER_NAME()` and `AssignedState`.
   * Applied `CREATE SECURITY POLICY Security.MerchantStateFilter` on `dbo.merchant_risk_360`.
   * *Verification:* Confirmed RLS filtering in action when querying as a mapped user assigned to a single state territory.
5. **Catalog Endorsements & Lineage:**
   * Applied **Promoted** / **Certified** endorsement badges and documented data classification in item descriptions (`OneLake Catalog`).
   * Verified the full dependency graph in Fabric **Lineage View** (`Pipeline` → `Lakehouse` → `Warehouse` → `Semantic Model` → `Power BI Report`). *(Note: Microsoft Purview Sensitivity Labels are supported in M365 E3/E5-licensed tenants).*

<img width="1387" height="627" alt="image" src="https://github.com/user-attachments/assets/b194b04f-93c6-4822-8c51-8fddc6bfaec2" />

<img width="1391" height="704" alt="image" src="https://github.com/user-attachments/assets/b12d2d89-c147-41da-a233-4e3745323b0f" />

---

### Phase 6: Power BI Semantic Model & Dashboard (`sm_merchant_risk_360` & `Merchant Risk 360 Dashboard`)
1. **Semantic Model & DAX Measures:**
   * Created **`sm_merchant_risk_360`** from `wh_merchant_governance` (`dbo.merchant_risk_360`).
   * Authored 4 core DAX measures:
     * `Total Merchants = COUNTROWS(merchant_risk_360)`
     * `Critical Risk Merchants = CALCULATE(COUNTROWS(merchant_risk_360), merchant_risk_360[risk_tier] = "CRITICAL")`
     * `Critical Risk % = DIVIDE([Critical Risk Merchants], [Total Merchants], 0)`
     * `Revenue at Risk = CALCULATE(SUM(merchant_risk_360[annual_revenue_est]), merchant_risk_360[risk_tier] IN {"CRITICAL", "HIGH"})`
2. **Executive Risk Overview Dashboard:**
   * **KPI Cards:** Total Merchants, Critical Risk Merchants, Critical Risk %, and Synthetic Revenue at Risk.
   * **Donut Chart:** Merchant breakdown by `risk_tier`.
   * **Bar Chart:** Critical Risk Merchants by `state`.
   * **Scatter Plot:** Synthetic Revenue vs. Rating Velocity (`annual_revenue_est` vs. `stars` / `star_velocity_delta`) segmented by `risk_tier`.
   * **Compliance & Governance View:** Merchant drill-down table displaying masked PII, `ingestion_batch`, and schema-evolved `kyc_status` / `pos_provider` columns.

<img width="1398" height="695" alt="image" src="https://github.com/user-attachments/assets/5b22a7f1-d8f5-4028-b428-f81b6418d182" />

<img width="1401" height="709" alt="image" src="https://github.com/user-attachments/assets/18e93343-af5a-47bd-9ab3-30811c8f0bd1" />


---

## Tools & Technologies Used
* **Microsoft Fabric:** Lakehouse (OneLake / Delta Lake), Data Warehouse (T-SQL), Data Factory Pipelines, Lineage View, OneLake Catalog
* **Data Engineering:** PySpark (nested JSON flattening, `explode`, Delta `mergeSchema`)
* **Governance & Security:** Dynamic Data Masking (DDM), Column-Level Security (CLS), Row-Level Security (RLS), Endorsements
* **BI & Analytics:** Power BI Semantic Models, DAX, Interactive Dashboards

---

## Dataset Attribution & Terms of Use
* **Source Dataset:** This project uses the [Yelp Open Dataset](https://www.yelp.com/dataset), made available by Yelp Inc. for **academic and educational purposes only** under the [Yelp Dataset Terms of Use](https://www.yelp.com/dataset/download).
* **No Redistribution:** Per Yelp's Terms of Use, raw dataset files, user-generated review text, and dataset-derived statistical summaries are **not** redistributed or published in this repository. To reproduce this project, download `yelp_dataset.tar` directly from Yelp after accepting their Data Agreement.
* **Synthetic Data:** All PII (`owner_name`, `owner_email`, `owner_phone`, `owner_ssn`) and financial/compliance fields (`merchant_ein`, `annual_revenue_est`, `credit_risk_band`, `kyc_status`, `aml_flags`, `pos_metadata`) are **100% synthetically generated** for demonstrating enterprise governance controls.
* **No Affiliation:** This project is an independent educational build and is not affiliated with, sponsored by, or endorsed by Yelp Inc.
