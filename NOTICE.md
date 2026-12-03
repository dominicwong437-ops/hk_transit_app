# NOTICE

HK_Commute uses data and services from third parties. This file lists attributions
and licence terms. It is not legal advice.

## Transit route and fare data
- **HK Bus Crawling** (https://github.com/hkbus/hk-bus-crawling), code licensed GPL-2.0.
  This project downloads the published `routeFareList.min.json` and transforms it with
  its own scripts (`tools/build_transit_db.py`). No source code from that repository is
  included here.
  Requested citation: "HK Bus Crawling@2021, https://github.com/hkbus/hk-bus-crawling".
  The README states no separate terms for the data file.
- **DATA.GOV.HK** open data (Transport Department, operators) used under the
  DATA.GOV.HK terms and conditions: https://data.gov.hk

## Bus interchange (BBI) rules
- Derived from 香港巴士大典 (https://hkbus.fandom.com/), licensed **CC BY-SA 3.0**
  (https://creativecommons.org/licenses/by-sa/3.0/). Files derived from it
  (`assets/hkbus_wiki_bbi.bin`, BBI parts of `hk_transit_db.bin`) are shared under
  the same licence.

## Ferry data
- Kaito ferry details (`tools/kaito_ferry.json`) derived from 香港渡輪大典, licensed
  **CC BY-SA**, verified against the revised edition. Derived data is shared under the
  same licence.
- Official ferry timetables and fares: operators' published information.

## Walking distances (walk_matrix.bin)
- Contains information derived from **OpenStreetMap** data © OpenStreetMap contributors,
  available under the **Open Database Licence (ODbL) 1.0**
  (https://www.openstreetmap.org/copyright). Computed with OSRM (foot profile).

## Maps
- Map tiles: © Map from Lands Department, HKSAR Government. Use is subject to the
  provider's terms.

## Real-time information
- Arrival times: public APIs of KMB/LWB, Citybus, NLB, GMB (Transport Department),
  MTR, Light Rail and MTR Bus. Data belongs to the respective operators.

## This project
- This repository does not carry an open-source licence file; all rights are reserved
  by the author, except that files derived from CC BY-SA sources (listed above) are
  shared under that licence, and third-party data keeps its own terms.
