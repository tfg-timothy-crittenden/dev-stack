# Guía de instalación local

## 1. Objetivo

Esta entrega contiene el código fuente de la plataforma web para la práctica guiada de la sección oral del TOEFL, la configuración de Docker Compose y un catálogo de materiales de demostración.

La instalación compila los cinco componentes Java y construye el frontend React dentro de contenedores Docker. Las imágenes de infraestructura se descargan de sus respectivos registros. La inicialización de bases de datos, MinIO, Debezium y datos de demostración se realiza automáticamente mediante contenedores de inicialización.

## 2. Requisitos

- Docker Engine con Docker Compose v2 en Linux, o Docker Desktop con contenedores Linux en Windows o macOS.
- Conexión a Internet durante la primera instalación.
- Se recomiendan 16 GB de RAM y al menos 25 GB de espacio libre en disco.
- Los puertos indicados en esta guía deben estar libres.

No es necesario instalar Java, Maven, Node.js, Python, Bash, Git, PostgreSQL ni Kafka en el sistema anfitrión para ejecutar la aplicación.

El procedimiento se ha validado en un equipo Windows con Docker Desktop y WSL2 sobre arquitectura AMD64. No se ha validado de forma independiente en macOS, en Linux nativo ni en ARM64. Algunos componentes de infraestructura pueden requerir emulación AMD64 en Apple Silicon.

La infraestructura de observabilidad utiliza el socket Docker del entorno Linux para obtener los registros de contenedores.

## 3. Instalación

1. Descomprimir el archivo ZIP de la entrega.
2. Iniciar Docker Desktop o el motor Docker.
3. Abrir un terminal en el directorio `TFG`, donde se encuentra `docker-compose.yml`.
4. Ejecutar:

```bash
docker compose up --build -d
```

La primera ejecución puede tardar varios minutos: Docker descarga las imágenes y dependencias, compila el código fuente e inicializa la infraestructura. El archivo `.env` incluido contiene exclusivamente la configuración del entorno local de evaluación.

El proceso sigue este orden:

1. Arranque de PostgreSQL, Kafka, ZooKeeper, Kafka Connect, MinIO y servicios auxiliares.
2. Restauración del catálogo de materiales y verificación de los recursos multimedia (`catalogue-init`).
3. Arranque de los servicios de usuarios y aulas, con sus respectivas migraciones Flyway.
4. Registro de los conectores Debezium y creación de cuentas de demostración (`cdc-init`).
5. Arranque del servicio de materiales y del API Gateway.
6. Creación de asignaciones de materiales y comprobación de las proyecciones (`assignments-init`).
7. Arranque de la aplicación frontend.

Los tres contenedores de inicialización deben finalizar con código de salida 0. No permanecen en ejecución.

Para consultar el estado:

```bash
docker compose ps -a
```

## 4. Acceso a la plataforma

Abrir http://localhost:3000 en el navegador cuando finalice la inicialización.

| Usuario | Correo electrónico | Rol |
|---|---|---|
| jsmith | john.smith@example.com | Estudiante |
| mdoe | mary.doe@example.com | Docente |
| rjohnson | robert.johnson@example.com | Administrador y docente |

La contraseña de las tres cuentas es `password`. Son credenciales públicas de demostración; no deben utilizarse en producción.

También es posible registrar nuevas cuentas desde la interfaz de la aplicación. Los correos enviados por la plataforma local pueden consultarse en Mailpit.

## 5. Catálogo de evaluación

Se incluye el catálogo verificado de la entrega, sin datos de cuentas ni aulas del entorno de producción.

| Elemento | Cantidad |
|---|---:|
| Materiales didácticos | 18 |
| Nodos de contenido | 252 |
| Recursos multimedia | 216 |

Los recursos se almacenan en MinIO. La inicialización verifica la existencia y el tamaño de los objetos referenciados en PostgreSQL.

## 6. Herramientas auxiliares

| Herramienta | Dirección |
|---|---|
| Aplicación web | http://localhost:3000 |
| API Gateway | http://localhost:8080 |
| Mailpit | http://localhost:8025 |
| Grafana | http://localhost:3001 |
| Kafka UI | http://localhost:8090 |
| Eureka | http://localhost:8761 |
| Consola MinIO | http://localhost:9001 |
| Prometheus | http://localhost:9090 |
| Kafka Connect | http://localhost:18084 |

Estas herramientas se publican únicamente en la interfaz local del anfitrión. No son necesarias para el uso habitual de la aplicación.

## 7. Detención y ejecuciones posteriores

Para detener la aplicación sin eliminar los datos:

```bash
docker compose stop
```

También se pueden eliminar los contenedores y la red conservando los volúmenes:

```bash
docker compose down
```

Para volver a arrancar:

```bash
docker compose up -d
```

Los volúmenes persistentes conservan las bases de datos, MinIO, los datos de Kafka y ZooKeeper y el estado de inicialización. Los contenedores de inicialización comprueban este estado y no vuelven a sobrescribir los datos existentes. Si se han eliminado las imágenes, ejecutar de nuevo `docker compose up --build -d`.

## 8. Diagnóstico de incidencias

```bash
docker compose ps -a
docker compose logs --tail=100
docker compose logs catalogue-init cdc-init assignments-init
docker compose logs --tail=100 material-service
```

Si la inicialización falla, identificar la causa antes de repetirla. Los contenedores rechazan una restauración inicial sobre bases de datos que ya contienen tablas o sobre un bucket no vacío. No eliminan datos automáticamente.

Las causas habituales incluyen puertos ocupados, memoria insuficiente, incompatibilidad de arquitectura o problemas de conectividad con los registros de imágenes y dependencias.

## 9. Reinicialización completa

**Advertencia:** este procedimiento elimina los datos del proyecto Compose, incluidas las cuentas, aulas, materiales y modificaciones creadas posteriormente. Utilizar únicamente si se desea recuperar el estado inicial de evaluación.

```bash
docker compose down --volumes
docker compose up --build -d
```

## 10. Pruebas y código fuente

El directorio `sources/` contiene las fuentes de los componentes de la aplicación. Las revisiones utilizadas se documentan en `SOURCE_REVISIONS.md`.

Los casos de prueba de sistema se incluyen en `system-tests/`. Su ejecución es opcional, requiere Java 21 y Maven en el anfitrión, y se describe en `system-tests/README.md`. Estas dependencias no son necesarias para instalar ni utilizar la plataforma.

## 11. Entorno de producción

La entrega está destinada exclusivamente a evaluación local. No requiere acceso a los servidores de producción, no incluye sus credenciales y no reproduce el despliegue distribuido mediante Docker Swarm.
