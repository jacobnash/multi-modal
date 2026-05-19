# TODOs

## Update deployment

~~Tagging and pushing local docker image journey-planner-opentripplanner to docker.io/biketripplanner/opentripplanner:VGN-20240112T204933~~

~~Tagging and pushing local docker image journey-planner-digitransit-ui to docker.io/biketripplanner/digitransit-ui:VGN-20240112T215516~~

## Error during cyclo bright style

LUA parsing error at the end of [Dockerfile](tileserver-gl/Dockerfile)

```
make \
  "REGION_URL=${REGION_URL}" \
  NAME=unnamed \
  MIN_LON=${MIN_LON} \
  MAX_LON=${MAX_LON} \
  MIN_LAT=${MIN_LAT} \
  MAX_LAT=${MAX_LAT} \
  data-tileserver-gl
```

https://www.openstreetmap.org/way/46706420

## Error creating Pelias data images

At these commands:

```
sudo docker compose -f build-pelias.yml build --pull polylines-gen
sudo docker compose -f build-pelias.yml run --rm polylines-gen
```
