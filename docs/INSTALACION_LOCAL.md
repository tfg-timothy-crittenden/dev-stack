# Guía de instalación local

## 1. Introducción

Esta guía describe el procedimiento de instalación y ejecución
en local de la plataforma web para la práctica guiada de la
sección oral del examen TOEFL.

El entorno se despliega mediante Docker Compose y utiliza
imágenes de contenedor precompiladas, identificadas mediante
sus respectivos digests SHA-256, con el objetivo de garantizar
la reproducibilidad del despliegue.

No es necesario compilar el código fuente ni instalar
individualmente los componentes de la arquitectura.

## 2. Requisitos previos

- Entorno Linux o Windows con WSL2.
- Docker Engine o Docker Desktop.
- Docker Compose v2.
- Git.
- Bash.
- Python 3.
- curl.
- tar y sha256sum o shasum.
- Conexión a Internet durante la instalación.

Se recomienda disponer de 16 GB de memoria RAM y de
al menos 25 GB de espacio libre en disco.

Docker debe estar en ejecución antes de iniciar la instalación.

El entorno está destinado exclusivamente a la evaluación
y al desarrollo local, no al despliegue en producción.

### Compatibilidad

La instalación se ha validado en Windows mediante WSL2
sobre arquitectura AMD64.

Los scripts se han adaptado para mejorar su portabilidad
a macOS. No obstante, no se ha realizado una validación
completa en dicho sistema operativo.

En equipos Apple Silicon, algunas imágenes requieren
emulación AMD64. Esta configuración no se ha validado.

## 3. Obtención del proyecto

Clonar la versión correspondiente a la entrega:

```bash
git clone --branch v1.0.0-rc.4 \
  https://github.com/tfg-timothy-crittenden/dev-stack.git

cd dev-stack
```

## 4. Descarga del catálogo de materiales

Ejecutar:

```bash
bash download-catalogue.sh
```

El script descarga automáticamente el catálogo de materiales
publicado como parte de la versión v1.0.0-rc.1, verifica su
integridad mediante SHA-256 y extrae su contenido en el
directorio correspondiente.

El catálogo contiene:

| Elemento | Cantidad |
|---|---:|
| Materiales didácticos | 18 |
| Nodos de contenido | 252 |
| Recursos multimedia | 216 |

El catálogo no contiene los datos de las cuentas de usuario
ni de las aulas del entorno de producción.

## 5. Primera ejecución

Ejecutar:

```bash
bash deploy-local.sh --init backups/material/2026-12-11_123226
```

Este comando automatiza las siguientes operaciones:

1. Creación de la configuración local a partir de la plantilla.
2. Descarga y arranque de los contenedores de infraestructura.
3. Restauración del catálogo en PostgreSQL y MinIO.
4. Inicialización de los esquemas de las bases de datos.
5. Registro de los conectores Debezium.
6. Creación de las cuentas de demostración.
7. Arranque ordenado de los microservicios.
8. Comprobación del estado de los servicios y conectores.
9. Arranque del API Gateway y de la aplicación frontend.

La primera ejecución puede tardar varios minutos,
especialmente durante la descarga de las imágenes.

La instalación se considera completada cuando aparece:

    Local application started successfully

## 6. Acceso a la aplicación

Abrir en el navegador:

http://localhost:3000

### Cuentas de demostración

| Usuario | Correo electrónico | Rol |
|---|---|---|
| jsmith | john.smith@example.com | Estudiante |
| mdoe | mary.doe@example.com | Profesor |
| rjohnson | robert.johnson@example.com | Administrador y profesor |

La contraseña de las tres cuentas de demostración es
`password`.

Estas credenciales son públicas y están destinadas
exclusivamente al entorno de evaluación local.
No deben utilizarse en producción.

También es posible registrar nuevas cuentas desde la
interfaz de la aplicación.

Los mensajes de correo electrónico generados en el entorno
local pueden consultarse mediante Mailpit.

## 7. Herramientas auxiliares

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

Estas herramientas permiten inspeccionar el funcionamiento
de la infraestructura, pero no son necesarias para el uso
habitual de la aplicación.

## 8. Detención del entorno

Para detener los contenedores conservando su estado:

```bash
docker compose --env-file .env.dev stop
```

## 9. Ejecuciones posteriores

Una vez realizada la instalación inicial, ejecutar:

```bash
bash deploy-local.sh
```

No debe utilizarse de nuevo el argumento --init sobre
una instalación existente.

## 10. Diagnóstico de incidencias

Consultar el estado de los contenedores:

```bash
docker compose --env-file .env.dev ps -a
```

Consultar los registros:

```bash
docker compose --env-file .env.dev logs --tail=100
```

Consultar los registros de un servicio concreto:

```bash
docker compose --env-file .env.dev logs --tail=100 material-service
```

Si la instalación inicial falla, debe identificarse la
causa antes de intentar repetir el procedimiento.

Los errores pueden deberse, entre otros motivos, a puertos
ocupados, memoria insuficiente o problemas de conectividad
con los registros de imágenes.

## 11. Reinicialización completa

ADVERTENCIA: el siguiente procedimiento elimina los datos
de la instalación local, incluidas las cuentas de usuario,
las aulas y los materiales creados posteriormente.

Únicamente debe utilizarse si se desea recuperar el estado
inicial del entorno de evaluación.

```bash
docker compose --env-file .env.dev down --volumes

bash deploy-local.sh --init backups/material/2026-12-11_123226
```

No ejecutar este procedimiento sobre un entorno que contenga
datos que deban conservarse.

## 12. Diferenciación respecto al entorno de producción

La instalación descrita en este documento utiliza Docker
Compose y está destinada a la ejecución en un único equipo.

El entorno de producción se despliega mediante Docker Swarm
sobre dos servidores VPS y dispone de una configuración
independiente.

No es necesario disponer de acceso a dichos servidores para
realizar la evaluación local de la aplicación.
