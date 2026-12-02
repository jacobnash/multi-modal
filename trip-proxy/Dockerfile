# Small reverse proxy in front of OpenTripPlanner that adds "leg swap":
# planning one part of a trip by a different mode. See proxy.py.
FROM python:3-alpine

# Time zone database for converting times between the pieces of a trip.
RUN apk add --no-cache tzdata

ENV PYTHONUNBUFFERED=1
WORKDIR /app
COPY proxy.py .

ARG TIMEZONE=America/Los_Angeles
ENV TIMEZONE=${TIMEZONE}
ENV OTP_UPSTREAM=http://opentripplanner:8080
ENV PORT=8080
EXPOSE 8080
USER nobody
CMD ["python", "./proxy.py"]

HEALTHCHECK --interval=15s --retries=5 --start-period=10s --timeout=5s \
 CMD wget -q -O /dev/null http://localhost:8080/trip-proxy/health || exit 1
