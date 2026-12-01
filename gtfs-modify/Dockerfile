# Fills in unknown bikes_allowed values per agency and vehicle type.
# Replaces github.com/langbein-daniel/gtfs-modifications, which can only
# set bikes_allowed for all trips at once.
ARG BUILD_NAME=build
FROM ${BUILD_NAME}-gtfs-data AS gtfs

FROM python:3-alpine
ENV PYTHONUNBUFFERED=1
WORKDIR /app
COPY fix_bikes_allowed.py *.json ./
COPY --from=gtfs /data/gtfs.zip     /data/input.zip
COPY --from=gtfs /data/credits.json /data/credits.json

# Name of the rules file in this directory.
ARG GTFS_MODIFICATION_PARAM=bikes-allowed-rules.json
RUN python ./fix_bikes_allowed.py "${GTFS_MODIFICATION_PARAM}" /data/input.zip /data/gtfs.zip \
    && rm /data/input.zip
