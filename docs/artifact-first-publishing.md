# Publicación source-to-Central

## Diseño

Cada repositorio fuente compila y prueba con Java 25 usando el workflow reutilizable del hub. Al crear un tag estable `vX.Y.Z`, el productor firma los artefactos, crea un bundle de Maven Central sin subirlo desde el repositorio fuente y adjunta el ZIP a un GitHub Release. Después envía al hub solo el repo, módulo, tag, versión y SHA-256.

El hub mantiene la allowlist de productores y los GAV en `releases/source-candidates.json`, descarga el ZIP inmutable del release, valida el hash, la firma y las coordenadas dentro del POM, y publica el bundle sin cambios por la Central Publisher Portal API. El hub no compila ni firma artefactos. Tras confirmar la publicación, abre un PR que actualiza la versión publicada del registro.

## Orden de bootstrap

1. Publicar `ether-parent:9.6.7` ya existente como padre de metadatos.
2. Publicar `ether-build-parent:1.0.0` desde `rafex/ether-parent`. Este POM concentra Java 25, plugins, dependencias y configuración de firma/publicación.
3. Publicar `ether-http-jetty12:9.6.2` desde su repositorio fuente, usando `ether-build-parent:1.0.0`.

El hub conserva subtrees para los releases actuales y su inventario. Los nuevos releases source-to-Central ya no dependen de incorporar el código fuente al hub para compilar.

## Flujo

```mermaid
sequenceDiagram
    participant Source as Repositorio fuente
    participant Release as GitHub Release
    participant Hub as ether-deployment-hub
    participant Central as Maven Central Portal
    Source->>Source: Java 25, pruebas, firma y bundle
    Source->>Release: adjunta central-bundle.zip
    Source->>Hub: repository_dispatch + versión + SHA-256
    Hub->>Release: descarga el bundle del tag
    Hub->>Hub: valida allowlist, GAV y SHA-256
    Hub->>Central: carga el bundle sin modificar
    Central-->>Hub: valida y publica automáticamente
    Hub->>Hub: abre PR para registrar la versión publicada
```

## Repositorios y credenciales

En cada repositorio fuente (`rafex/ether-parent` y `rafex/ether-http-jetty12`) se configura:

- `GPG_PRIVATE_KEY_B64`: llave privada ASCII-armored codificada en Base64.
- `MAVEN_GPG_PASSPHRASE`: passphrase de la llave.
- `HUB_DISPATCH_TOKEN`: GitHub App token o fine-grained PAT con permiso `contents:write` sobre `rafex/ether-deployment-hub`.

En el hub:

- `OSSRH_USERNAME` y `OSSRH_PASSWORD`: token de usuario del Central Publisher Portal.

El evento no transporta credenciales ni el ZIP. La publicación automática solo ocurre después de validar la allowlist, el tag, la versión, las coordenadas y el checksum.

## Idempotencia y recuperación

- Una versión estable no se puede reemplazar en Maven Central.
- El publicador detecta primero si el POM ya está en Central y espera el estado final del deployment Portal.
- Si Central rechaza el bundle, el job queda fallido con los errores del deployment; el release de GitHub conserva el ZIP para diagnóstico.
- `releases/source-candidates.json` separa el intake source-to-Central del planificador legacy basado en subtrees. Así el módulo bootstrap no queda programado por error en cada release legacy.
- Después de publicar, el hub abre o actualiza un PR del registro source-candidates con la versión confirmada en Central.

## Validación local

El adapter ya pasó `mvn clean verify` con Temurin 25 y se generó su bundle con `-DskipUpload=true`. Esta prueba no firma ni publica; la firma real se ejecuta solo en GitHub con los secretos del repositorio.

## Referencias

- [Central Publishing Maven Plugin: `skipUpload`](https://central.sonatype.org/publish/publish-portal-maven/)
- [Central Publisher Portal API: upload y estado](https://central.sonatype.org/publish/publish-portal-api/)
- [Requisitos y formato del bundle Maven](https://central.sonatype.org/publish/publish-portal-upload/)
