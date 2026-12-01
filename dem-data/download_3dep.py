#!/usr/bin/env python3
"""Download the USGS 3DEP 1 arc-second (approx. 30 m) elevation tiles covering a bounding box.

3DEP is a bare-earth terrain model of the United States. A surface model such as
Copernicus GLO-30 includes building and tree heights, which makes flat city
streets look hilly and distorts bicycle routing.

Source: https://www.usgs.gov/3d-elevation-program (public domain)
Heights are in metres above NAVD88 (a geoid based datum).

usage: download_3dep.py MIN_LON MIN_LAT MAX_LON MAX_LAT OUT_DIR
"""
import json
import math
import os
import shutil
import sys
import urllib.error
import urllib.request

BASE_URL = "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1/TIFF/current"
CREDITS = [{
    "license": "Public domain",
    "text": "Elevation data from the U.S. Geological Survey 3D Elevation Program (3DEP). https://www.usgs.gov/3d-elevation-program",
}]


def tile_name(north: int, west: int) -> str:
    """1x1 degree tiles are named after their north-west corner, e.g. n38w123 covers 37..38 N, 123..122 W."""
    ns = "n" if north >= 0 else "s"
    ew = "w" if west < 0 else "e"
    return f"{ns}{abs(north):02d}{ew}{abs(west):03d}"


def main() -> None:
    min_lon, min_lat, max_lon, max_lat = (float(a) for a in sys.argv[1:5])
    out_dir = sys.argv[5]
    os.makedirs(out_dir, exist_ok=True)

    downloaded = 0
    for south in range(math.floor(min_lat), math.ceil(max_lat)):
        for west in range(math.floor(min_lon), math.ceil(max_lon)):
            name = tile_name(south + 1, west)
            url = f"{BASE_URL}/{name}/USGS_1_{name}.tif"
            try:
                with urllib.request.urlopen(url, timeout=300) as response, \
                        open(os.path.join(out_dir, f"{name}.tif"), "wb") as f:
                    shutil.copyfileobj(response, f)
            except urllib.error.HTTPError as e:
                if e.code in (403, 404):
                    # Tiles that contain only ocean do not exist.
                    print(f"skipped {name} (HTTP {e.code}, no land in this tile)")
                    continue
                raise
            downloaded += 1
            print(f"downloaded {name}")

    if downloaded == 0:
        sys.exit("No elevation tile found for the bounding box.")
    with open(os.path.join(out_dir, "credits.json"), "w") as f:
        json.dump(CREDITS, f)


if __name__ == "__main__":
    main()
