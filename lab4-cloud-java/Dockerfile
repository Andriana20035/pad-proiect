# Imagine unica pentru toate serviciile (storage, backend, proxy); rolul se alege prin argumente.
FROM maven:3.9-eclipse-temurin-17 AS build
WORKDIR /src
COPY pom.xml .
COPY app/pom.xml app/
COPY mcp-server/pom.xml mcp-server/
RUN mvn -B -q -pl app -am dependency:go-offline || true
COPY app/src app/src
RUN mvn -B -q -pl app -am -DskipTests package

FROM eclipse-temurin:17-jre
# Utilizator neprivilegiat cu UID fix (10001): acelasi proprietar pentru volumul de date pe orice VM.
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --home-dir /app --shell /usr/sbin/nologin app \
 && mkdir -p /app/data \
 && chown -R app:app /app
WORKDIR /app
COPY --from=build --chown=app:app /src/app/target/lab4-app.jar /app/lab4-app.jar
COPY docker/healthcheck.sh /usr/local/bin/healthcheck
RUN chmod 0755 /usr/local/bin/healthcheck
ENV LAB3_BIND_HOST=0.0.0.0 \
    HEALTH_PORT=18080
USER app:app
EXPOSE 9011 9012 9020 18080
# HEALTH_PORT se seteaza per serviciu in docker-compose (9020 storage, 9011/9012 DW, 18080 proxy).
HEALTHCHECK --interval=15s --timeout=3s --start-period=30s --retries=3 CMD ["healthcheck"]
ENTRYPOINT ["java","-jar","/app/lab4-app.jar"]
CMD ["proxy"]
