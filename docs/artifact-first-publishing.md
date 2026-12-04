# Publicación source-to-Central

## Diseño

Cada repositorio fuente compila y verifica con Java 25 usando el workflow reutilizable del hub. Al crear un tag estable `vX.Y.Z`, el productor crea un bundle Maven sin subirlo a Central y lo adjunta, junto con su SHA-256, a un GitHub Release inmutable.

El hub consulta periódicamente los releases de los repositorios permitidos en `releases/source-candidates.json`. Valida el tag, la versión, el bundle, su checksum y las coordenadas Maven. El propio hub firma los artefactos con su llave GPG y publica el bundle firmado mediante Central Publisher Portal API. Tras confirmar `PUBLISHED`, abre un PR para registrar la versión.

La firma y las credenciales de Central permanecen en el hub. Los repositorios fuente no necesitan llaves GPG, contraseñas, PAT ni secretos para avisar al hub.

## Orden de bootstrap

1. `ether-parent:9.6.7` ya está publicado y es el padre de metadatos.
2. Publicar `ether-build-parent:1.0.0` desde `rafex/ether-parent`.
3. Publicar `ether-http-jetty12:9.6.2` desde su repositorio fuente, usando `ether-build-parent:1.0.0`.

El hub conserva subtrees para los releases actuales y su inventario. Estos nuevos releases no dependen de incorporar el código fuente al hub para compilar.

## Flujo

```mermaid
sequenceDiagram
    participant Source as Repositorio fuente
    participant Release as GitHub Release
    participant Hub as ether-deployment-hub
    participant Central as Maven Central Portal
    Source->>Source: Java 25, pruebas y bundle sin publicar
    Source->>Release: central-bundle.zip + SHA-256
    Hub->>Release: busca releases registrados cada 30 minutos
    Hub->>Hub: valida allowlist, tag, GAV y SHA-256
    Hub->>Hub: firma artefactos con llave central
    Hub->>Central: carga el bundle firmado
    Central-->>Hub: valida y publica automáticamente
    Hub->>Hub: abre PR para registrar la versión publicada
```

## Credenciales

Solo el hub requiere estos secretos:

- `GPG_PRIVATE_KEY_B64` y `MAVEN_GPG_PASSPHRASE` para firmar los artefactos.
- `OSSRH_USERNAME` y `OSSRH_PASSWORD` para publicar en Central Publisher Portal.

Los workflows de origen solo requieren su `GITHUB_TOKEN` para adjuntar assets al release del propio repositorio.

## Idempotencia y recuperación

- Una versión estable no se puede reemplazar en Maven Central.
- El hub valida el checksum del asset antes de firmar y valida las coordenadas del POM antes de publicar.
- Si el POM ya está en Central, el publicador trata la operación como completada y continúa actualizando el registro.
- Si Central rechaza el bundle, el job queda fallido con los errores del deployment; el release de GitHub conserva el bundle original para diagnóstico.
- `releases/source-candidates.json` separa este intake del planificador legacy basado en subtrees.
- Tras publicar, el hub abre o actualiza un PR con la versión confirmada. Ese PR debe integrarse antes de considerar registrada la siguiente versión.

## Validación local

El adapter pasó `mvn clean verify` con Temurin 25 y el bundle local se generó con `-DskipUpload=true`. La publicación real solo ocurre en GitHub Actions después de que el hub detecta el release.

## Referencias

- [Central Publishing Maven Plugin: `skipUpload`](https://central.sonatype.org/publish/publish-portal-maven/)
- [Central Publisher Portal API: upload y estado](https://central.sonatype.org/publish/publish-portal-api/)
- [Requisitos y formato del bundle Maven](https://central.sonatype.org/publish/publish-portal-upload/)
