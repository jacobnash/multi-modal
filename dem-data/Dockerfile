# Downloads Copernicus GLO-30 elevation tiles covering the bounding box.
# Replaces github.com/langbein-daniel/dem-download, which only covers Europe.
#
# /data contains multiple *.tif files and credits.json
FROM python:3-alpine

# Unbuffered output, otherwise output appears with great delay
ENV PYTHONUNBUFFERED=1

WORKDIR /app
COPY download_glo30.py .

ARG MIN_LON
ARG MAX_LON
ARG MIN_LAT
ARG MAX_LAT
RUN python ./download_glo30.py "${MIN_LON}" "${MIN_LAT}" "${MAX_LON}" "${MAX_LAT}" /data
