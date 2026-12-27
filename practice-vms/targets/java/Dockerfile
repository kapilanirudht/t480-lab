# Built from the checked-out source, so the code you review is the code that runs.
FROM maven:3.9-eclipse-temurin-8 AS build
WORKDIR /src
COPY . .
RUN mvn -B -q -DskipTests package

FROM eclipse-temurin:8-jre
COPY --from=build /src/target/*.jar /app.jar
EXPOSE 8080 5005
# 5005 is the JDWP port for remote debugging.
ENTRYPOINT ["java", "-agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=5005", "-jar", "/app.jar"]
