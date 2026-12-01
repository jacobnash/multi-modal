#!/usr/bin/env python3
"""Download the Copernicus GLO-30 DEM tiles (1x1 degree GeoTIFFs) covering a bounding box.

Source: public AWS Open Data bucket, https://registry.opendata.aws/copernicus-dem/
Heights are in metres above the EGM2008 geoid.

usage: download_glo30.py MIN_LON MIN_LAT MAX_LON MAX_LAT OUT_DIR
"""
import json
import math
import os
import shutil
import sys
import urllib.error
import urllib.request

BASE_URL = "https://copernicus-dem-30m.s3.amazonaws.com"
CREDITS = [{
    "license": "Copernicus DEM licence, https://spacedata.copernicus.eu/collections/copernicus-digital-elevation-model",
    "text": "Elevation data produced using Copernicus WorldDEM-30 (c) DLR e.V. 2010-2014 and (c) Airbus Defence "
            "and Space GmbH 2014-2018 provided under COPERNICUS by the European Union and ESA; all rights reserved.",
}]


def tile_name(lat: int, lon: int) -> str:
    """Tiles are named after their south-west corner."""
    ns = "N" if lat >= 0 else "S"
    ew = "E" if lon >= 0 else "W"
    return f"Copernicus_DSM_COG_10_{ns}{abs(lat):02d}_00_{ew}{abs(lon):03d}_00_DEM"


def main() -> None:
    min_lon, min_lat, max_lon, max_lat = (float(a) for a in sys.argv[1:5])
    out_dir = sys.argv[5]
    os.makedirs(out_dir, exist_ok=True)

    downloaded = 0
    # math.ceil(max) - 1: a bounding box ending exactly on a degree line does not need the next tile.
    for lat in range(math.floor(min_lat), math.ceil(max_lat)):
        for lon in range(math.floor(min_lon), math.ceil(max_lon)):
            name = tile_name(lat, lon)
            url = f"{BASE_URL}/{name}/{name}.tif"
            try:
                with urllib.request.urlopen(url, timeout=120) as response, \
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
