# Small reverse proxy in front of OpenTripPlanner that adds fares and "leg swap"
# (planning one part of a trip by a different mode). See proxy.py and FARES.md.
ARG BUILD_NAME=build
FROM ${BUILD_NAME}-gtfs-filtered AS gtfs

FROM python:3-alpine

# Time zone database for converting times between the pieces of a trip.
RUN apk add --no-cache tzdata

ENV PYTHONUNBUFFERED=1
WORKDIR /app
COPY proxy.py fares.py build_fare_data.py ./

# Fare tables for the fare engine, taken from the same GTFS feed that the router uses.
COPY --from=gtfs /data/gtfs.zip /tmp/gtfs.zip
RUN python ./build_fare_data.py /tmp/gtfs.zip ./fares.json && rm /tmp/gtfs.zip

ARG TIMEZONE=America/Los_Angeles
ENV TIMEZONE=${TIMEZONE}
ENV OTP_UPSTREAM=http://opentripplanner:8080
ENV PORT=8080
EXPOSE 8080
USER nobody
CMD ["python", "./proxy.py"]

HEALTHCHECK --interval=15s --retries=5 --start-period=10s --timeout=5s \
 CMD wget -q -O /dev/null http://127.0.0.1:8080/trip-proxy/health || exit 1
# 127.0.0.1, not localhost: that can resolve to ::1, and the proxy listens on IPv4 only.
