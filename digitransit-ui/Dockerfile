# Digitransit UI (the BikeTripPlanner fork) with the changes in bay-area.patch:
# - bikeshare networks configurable with BIKESHARE_NETWORKS, including stations on the map
# - distances in miles/feet and speeds in mph with DISTANCE_UNITS=imperial
# - transit operators that can be switched off, configurable with OPERATOR_FILTERS
# - cable cars as a transport mode, and labels that fit the Bay Area
# - regular bike or e-bike (BIKE_TYPES_ENABLED), changing one part of a trip (LEG_SWAP_ENABLED)
#
# Apart from the first stage and the two new arguments, this follows the
# Dockerfile of the fork.

# End of life, but the UI does not build with newer Node.js versions.
FROM node:12 AS src
ARG DIGITRANSIT_UI_REPO=https://github.com/langbein-daniel/digitransit-ui.git
# Head of branch v3-btp.
ARG DIGITRANSIT_UI_COMMIT=bbac313f081de10c49042d3491c410d54d9c7418
RUN git init -q /src \
    && cd /src \
    && git remote add origin "${DIGITRANSIT_UI_REPO}" \
    && git fetch -q --depth 1 origin "${DIGITRANSIT_UI_COMMIT}" \
    && git checkout -q FETCH_HEAD
COPY bay-area.patch /tmp/bay-area.patch
RUN cd /src && git apply /tmp/bay-area.patch && rm -rf .git

FROM node:12 AS builder

# Where the app is built and run
ENV WORK=/opt/digitransit-ui
# Used indirectly for saving npm logs etc.
ENV HOME=/opt/digitransit-ui

# Tell Playwright not to download browser binaries, as it is only used for testing (not building).
ENV PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1

WORKDIR ${WORK}
COPY --from=src /src ${WORK}

RUN yarn install
RUN yarn setup
RUN OPENSSL_CONF=/dev/null yarn build
RUN rm -rf static docs test /tmp/* .cache
RUN yarn cache clean --all

FROM node:12
WORKDIR /opt/digitransit-ui
COPY --from=builder /opt/digitransit-ui /opt/digitransit-ui

ENV NODE_OPTS='--title=BikeTripPlanner'

ARG CONFIG=btp
ENV CONFIG=${CONFIG}

ARG TIMEZONE=Europe/Berlin
ENV TIMEZONE=${TIMEZONE}

ARG DATA_SOURCES_PARAGRAPHS='[]'
ENV DATA_SOURCES_PARAGRAPHS=${DATA_SOURCES_PARAGRAPHS}

ARG MIN_LON
ARG MAX_LON
ARG MIN_LAT
ARG MAX_LAT
ENV MIN_LON=${MIN_LON}
ENV MAX_LON=${MAX_LON}
ENV MIN_LAT=${MIN_LAT}
ENV MAX_LAT=${MAX_LAT}

ARG MIN_ZOOM=9
ENV MIN_ZOOM=${MIN_ZOOM}

# 'metric' or 'imperial'
ARG DISTANCE_UNITS=metric
ENV DISTANCE_UNITS=${DISTANCE_UNITS}

# JSON object of bikeshare networks, keyed by the network id that OpenTripPlanner reports.
ARG BIKESHARE_NETWORKS='{}'
ENV BIKESHARE_NETWORKS=${BIKESHARE_NETWORKS}

# JSON array of transit operators that can be switched off in the trip settings.
ARG OPERATOR_FILTERS='[]'
ENV OPERATOR_FILTERS=${OPERATOR_FILTERS}

# 'true' offers a choice between regular bike and e-bike in the trip settings.
ARG BIKE_TYPES_ENABLED=false
ENV BIKE_TYPES_ENABLED=${BIKE_TYPES_ENABLED}

# 'true' lets the rider change one part of a trip. Needs OTP_URL to point at trip-proxy.
ARG LEG_SWAP_ENABLED=false
ENV LEG_SWAP_ENABLED=${LEG_SWAP_ENABLED}

# 'true' shows fares. Needs OTP_URL to point at trip-proxy, which computes them.
ARG FARES_ENABLED=false
ENV FARES_ENABLED=${FARES_ENABLED}

ARG APP_TITLE=BikeTripPlanner
ENV APP_TITLE=${APP_TITLE}
ARG APP_DESCRIPTION='Plan trips with bike & transit'
ENV APP_DESCRIPTION=${APP_DESCRIPTION}

ARG FEEDBACK_URL=https://github.com/langbein-daniel/BikeTripPlanner/issues
ENV FEEDBACK_URL=${FEEDBACK_URL}

ARG PORT=8080
ENV PORT=${PORT}
EXPOSE ${PORT}

ARG OTP_TIMEOUT=20000
ENV OTP_TIMEOUT=${OTP_TIMEOUT}

CMD yarn run start

# Fetch the 'About this service' page.
HEALTHCHECK --interval=15s --retries=3 --start-period=30s --timeout=5s \
 CMD curl -sSf 'http://localhost:8080/tietoja-palvelusta' | grep 'About this service' || exit 1
