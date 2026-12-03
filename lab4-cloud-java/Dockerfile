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
WORKDIR /app
COPY --from=build /src/app/target/lab4-app.jar /app/lab4-app.jar
ENV LAB3_BIND_HOST=0.0.0.0
EXPOSE 9011 9012 9020 18080
ENTRYPOINT ["java","-jar","/app/lab4-app.jar"]
CMD ["proxy"]
