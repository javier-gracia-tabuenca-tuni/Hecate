# Vocabulary comparison: Hecate (Pantheon) vs FinOMOP

**Question:** which vocabularies does the public Hecate (https://hecate.pantheon-hds.com) have that our FinOMOP build
does not, and the other way round? What does the difference mean for search?

## Method

- **Hecate:** it publishes no vocabulary list. For each vocabulary in the Athena download list, I searched
  `/api/search?vocabulary_id=<id>` with several queries suited to that vocabulary and counted it as present if any result came
  from it (2026-11-30). A vocabulary my queries missed could still be there, so "not found" is strong evidence, not proof.
- **FinOMOP:** `VOCABULARY.csv` and `CONCEPT.csv` in `FinOMOP_vocabularies.zip` (94 vocabularies, 7.65 M concepts).
- **Athena list:** the 117 vocabularies in the Athena download page (2026-11).

| | Count |
|---|---|
| Vocabularies in the Athena list | 117 |
| ...found in Hecate | 94 |
| ...in FinOMOP | 33 |
| In both | 33 |
| **In Hecate, not in FinOMOP** | **61** |
| **In FinOMOP, not in Hecate** | **24** with concepts (+ `ProcedureModifier`, registered but empty) |
| In neither (licensed or "currently not available" in Athena) | 23 |

The rest of FinOMOP's 94 are OMOP's own metadata and type vocabularies (Domain, Visit Type, Type Concept, UB04 …), which both have.

## In Hecate, not in FinOMOP (61)

| Group | Vocabularies |
|---|---|
| **Synonym and abbreviation sources** | **MedDRA**, **SMQ**, **UK Biobank**, **CIEL**, **MeSH**, Read, OXMIS, NCIt, Mondo, ORPHAcode, CDISC, EORTC QLQ, PPI |
| Condition and procedure classifications | ICD10CM, ICD10GM, ICD10CN, ICD9ProcCN, CIM10, KCD7, OPS, CCAM, SUS, EDI, DRG, MDC, APC |
| Drugs | NDFRT, VANDF, VA Class, Multum, GCN_SEQNO, dm+d, DPD, BDPM, AMT, GGR, KDC, NCCD, JMDC, EphMRA ATC, NFC, OMOP Invest Drug, CVX |
| Oncology and genomics | CIViC, CGI, JAX, OncoKB, OncoTree, CTD |
| Other | PCORNet, Cohort, Provider, Supplier, SNOMED Veterinary, NHS Ethnic Category, NHS Place of Service, KNHIS, CO-CONNECT, CO-CONNECT MIABIS, CO-CONNECT TWINS, SG COHORTS |

### Why this can affect search performance

Hecate searches concept **names and synonyms** and then maps non-standard hits to the standard concept ("Maps to").
So a vocabulary that is not itself used for analysis still helps: its names and abbreviations become extra search
text for the standard concepts. MedDRA, CIEL and UK Biobank are the clearest case in the benchmark. Their
abbreviations ("TIA", "DVT", "CHF") and eponyms are exact matches in Pantheon and map to the standard SNOMED concept
with score 1.0. In FinOMOP those queries have nothing exact to hit, so they depend on the embedding model alone.

- **Measured:** the benchmark attributes most of Pantheon's wins on abbreviations and eponyms to these vocabularies
  (see `Embeddings/4_Benchmark/README.md`, analysis and "Runs" sections). They are not the search engine's strength, but a data advantage.
- **Not measured:** the other synonym sources in the table (MeSH, Read, OXMIS, NCIt, Mondo, ORPHAcode, …) probably help in
  the same way, but I haven't tested them separately.
- **Side effect in the other direction:** FinOMOP's own short names can win exact matches that Pantheon doesn't have
  ("CHF" matches a currency code, "CKD" a Finnish procedure code), which hurts abbreviations on our side.
- **Why it matters less for the Finnish use case:** the sets that use FinOMOP's own codes (B and D) are unaffected, and
  the `Clinical term:` label brought set A above Pantheon even without these vocabularies. Abbreviations are still the weakest category.
- **ICD10CM** is the one Hecate vocabulary also in the Athena "checked" selection that FinOMOP lacks (FinOMOP has WHO ICD10).
  It matters for queries that use US-style condition names.

## In FinOMOP, not in Hecate: the Finland-only vocabularies

These are custom FinOMOP vocabularies (concept ids above 2,000,000,000, all non-standard) for Finnish source data.
Public Hecate does not have any of them, and searches for their names return nothing.

| Vocabulary | What it is | Concepts |
|---|---|---|
| LABfi_ALL | Laboratory codes, Finland (all sources) | 23,245 |
| SNOMED2fi | SNOMED-2 Finnish | 22,629 |
| VNRfi | VNR numbers (Finnish drug packages) | 21,096 |
| NCSPfi | Nordic procedure codes (NCSP) | 11,965 |
| ICD9fi | ICD-9 Finnish | 9,526 |
| ICD8fi | ICD-8 Finnish | 6,863 |
| LABfi | Laboratory Finnish | 4,223 |
| ICD10fi | ICD-10 Finnish extension | 4,066 |
| MICROBEfi | Microbiology Finnish | 1,898 |
| FGVisitType | Visit types | 1,697 |
| FHL | Finnish Hospital League | 1,639 |
| ICPC | ICPC (primary care) | 1,443 |
| MICROBEfi_TKU | Microbiology, Turku | 884 |
| LABfi_HUS | Laboratory, Helsinki University Hospital | 854 |
| ProfessionalCode | Professional codes | 648 |
| SPAT | Spatial (places) | 420 |
| LABfi_TMP | Laboratory, Tampere | 362 |
| REIMB | Reimbursement | 267 |
| LABfi_TKU | Laboratory, Turku | 206 |
| UNITfi | Units, Finland | 196 |
| HPN | Heart patients (new) | 190 |
| MEDSPECfi | Medical specialties | 74 |
| KantaServiceProvider | Kanta service providers | 9 |
| HPO\* | Finnish custom concepts | 64 |
| ProcedureModifier | Procedure modifiers | 0 (registered only) |

\* **HPO is a name clash.** Hecate's `HPO` is the real Human Phenotype Ontology; FinOMOP's `HPO` holds 64 Finnish
custom concepts. The real HPO is not in FinOMOP.

These vocabularies carry the 47,381 Finnish synonyms (language 4181730) and are the reason set D (Finnish synonyms) scores
1.000 for us and 0.304 for Pantheon. Searching in Finnish is the purpose of the FinOMOP build, so they are not a gap to close.

## Options

| Option | What | Effect | Cost |
|---|---|---|---|
| **A. Keep as is** | FinOMOP only | Finnish search works; abbreviations and eponyms depend on the embedding | None |
| **B. Add free synonym vocabularies** | CIEL, UK Biobank, MeSH, Read, OXMIS, NCIt, Mondo, ORPHAcode, HPO (real; needs a different vocabulary_id than the Finnish `HPO`) from Athena | Extra exact matches for abbreviations, eponyms and lay terms, which map to standard concepts | Re-embedding the new names and synonyms, plus a Postgres reload. The last full build took 3.77 h and about €22.71; the new vocabularies add less |
| **C. Also add MedDRA** | Needs an Athena licence (EULA) | The biggest source of abbreviations in the benchmark | As B, plus the licence |
| **D. Also add national editions** | ICD10CM, ICD10GM, … | Better coverage of source names outside Finland | As B; little value for Finnish use |

Option B is the cheapest next step for the abbreviation gap. Adding a vocabulary only helps if its concepts have "Maps to"
a standard concept; check that before building. Re-run the benchmark (set A) afterwards.

## Not available anywhere (23)

Neither Hecate nor FinOMOP has: GPI, Indication, ETC, Multilex, Gemscript, DA_France, LPD_Australia, GRR, LPD_Belgium, CDT,
ISBT, ISBT Attribute, CAP (licence required in Athena); CCS, AMIS, EU Product, MEDRT, HGNC, COSMIC ("currently not
available"); MMI, Specimen Type, ClinVar, IIS (free but not loaded in Hecate).
