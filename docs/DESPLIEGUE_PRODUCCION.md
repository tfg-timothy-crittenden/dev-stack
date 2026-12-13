# Guía de despliegue en producción

## 1. Introducción

El entorno de producción de la plataforma se despliega
mediante Docker Swarm sobre dos servidores VPS.

A diferencia del entorno local, basado en Docker Compose,
esta configuración permite distribuir los servicios entre
distintos nodos, gestionar su ciclo de vida y configurar
políticas de replicación y ubicación de contenedores.

El despliegue utiliza imágenes precompiladas identificadas
mediante digests SHA-256.

## 2. Topología de la infraestructura

El clúster está compuesto por dos nodos:

| Característica | Nodo principal | Nodo secundario |
|---|---|---|
| Rol en Swarm | Manager | Worker |
| CPU | 4 vCPU | 2 vCPU |
| Memoria RAM aproximada | 8 GB | 4 GB |
| Etiqueta | stateful=true | stateless=true |
| Función principal | Persistencia y gestión | Ejecución de servicios |

El nodo principal aloja los componentes que requieren
almacenamiento persistente, además de gestionar el clúster.

El nodo secundario permite distribuir la carga de los
servicios que no requieren almacenamiento local persistente.

## 3. Distribución de servicios

| Componente | Ubicación | Réplicas configuradas |
|---|---|---:|
| PostgreSQL de usuarios | Stateful | 1 |
| PostgreSQL de materiales | Stateful | 1 |
| PostgreSQL de aulas | Stateful | 1 |
| MinIO | Stateful | 1 |
| Kafka | Stateful | 1 |
| ZooKeeper | Stateful | 1 |
| Kafka Connect / Debezium | Stateless | 1 |
| Servicio de usuarios | Ambos nodos | 2 |
| Servicio de materiales | Ambos nodos | 2 |
| Servicio de aulas | Ambos nodos | 2 |
| API Gateway | Ambos nodos | 2 |
| Frontend | Manager | 1 |
| Caddy | Manager | 1 |
| Eureka | Sin restricción explícita | 1 |
| Mailpit | Sin restricción explícita | 1 |

Los tres microservicios de dominio y el API Gateway
tienen configurado un máximo de una réplica por nodo.

Durante la migración realizada en diciembre de 2026,
estos servicios se pusieron en funcionamiento inicialmente
con una sola réplica cada uno.

Por tanto, debe distinguirse entre el número de réplicas
declarado en el fichero de despliegue y el número de
réplicas efectivamente ejecutadas durante dicha migración.

## 4. Ficheros de despliegue

| Fichero | Función |
|---|---|
| docker-stack.prod.yml | Configuración principal de producción |
| docker-stack.bootstrap.yml | Configuración de inicialización |
| deploy-stack.sh | Validación y despliegue del stack |
| scripts/provision-swarm.sh | Preparación de nodos y volúmenes |
| scripts/import-material-swarm.sh | Importación del catálogo |
| scripts/register-debezium-connectors.sh | Registro de conectores CDC |
| .env.prod.example | Plantilla de variables de entorno |
| Caddyfile.example | Plantilla del proxy inverso |
| nginx/frontend.conf | Configuración del servidor frontend |

## 5. Preparación del clúster

### 5.1. Requisitos

- Dos servidores Linux con Docker Engine.
- Conectividad entre ambos nodos.
- Acceso administrativo a Docker.
- Acceso a los registros de imágenes.
- Nombres de dominio y registros DNS.
- Bash y Python 3.
- Espacio suficiente para imágenes y datos persistentes.

El tráfico interno del clúster debe permitirse entre
los nodos, evitando exponer innecesariamente los puertos
de administración y comunicación interna a Internet.

### 5.2. Inicialización de Docker Swarm

En el nodo principal:

```bash
docker swarm init --advertise-addr IP_MANAGER
```

Obtener el comando de incorporación del nodo secundario:

```bash
docker swarm join-token worker
```

Ejecutar el comando generado en el nodo secundario.

Desde el manager, comprobar el estado del clúster:

```bash
docker node ls
```

Ambos nodos deben encontrarse en estado Ready y Active.

Este procedimiento solo es necesario cuando se crea
un clúster nuevo.

### 5.3. Preparación de nodos y volúmenes

Desde el nodo principal:

```bash
bash scripts/provision-swarm.sh NOMBRE_MANAGER NOMBRE_WORKER
```

El script comprueba los roles y el estado de los nodos,
configura las etiquetas de ubicación y verifica la
existencia de los volúmenes requeridos.

Si detecta volúmenes inexistentes, solicita confirmación
explícita antes de crearlos.

Los volúmenes existentes se conservan.

## 6. Persistencia

Los datos persistentes se almacenan mediante volúmenes
externos de Docker.

| Volumen | Contenido |
|---|---|
| tfg-prod-v2_user-db-data | Base de datos de usuarios |
| tfg-prod-v2_material-db-data | Base de datos de materiales |
| tfg-prod-v2_classroom-db-data | Base de datos de aulas |
| tfg-prod-v2_minio-data | Recursos multimedia |
| tfg-prod-v2_kafka-data | Datos de Kafka |
| tfg-prod-v2_zookeeper-data | Estado de ZooKeeper |
| tfg-prod-v2_zookeeper-log | Registros de ZooKeeper |
| tfg-prod_caddy-data | Certificados y datos de Caddy |
| tfg-prod_caddy-config | Configuración persistente de Caddy |

La declaración de los volúmenes como externos permite
separar su ciclo de vida del ciclo de vida del stack.

No obstante, los volúmenes utilizan almacenamiento local
del nodo principal y no se replican automáticamente
entre los servidores.

## 7. Configuración de producción

### 7.1. Variables de entorno

En una instalación nueva:

```bash
cp .env.prod.example .env.prod
chmod 600 .env.prod
```

Completar las variables necesarias antes del despliegue.

La configuración incluye:

- Credenciales independientes para las bases de datos.
- Credenciales de almacenamiento MinIO.
- Secreto utilizado para la firma de JWT.
- Secreto HMAC para tokens de la aplicación.
- Clave de autenticación interna entre servicios.
- Direcciones públicas de la aplicación.
- Orígenes permitidos mediante CORS.
- Direcciones de verificación e invitación por correo.
- Dirección del remitente de correo electrónico.

Los secretos criptográficos pueden generarse mediante:

```bash
openssl rand -hex 32
```

Debe generarse un valor independiente para cada secreto.

El fichero .env.prod no debe incorporarse al repositorio.

Actualmente, los secretos se suministran mediante variables
de entorno. La adopción de Docker Swarm Secrets constituye
una posible mejora futura.

### 7.2. Proxy inverso y HTTPS

Crear la configuración de Caddy a partir de la plantilla:

```bash
cp Caddyfile.example Caddyfile
```

Adaptar los dominios y configurar la autenticación
de acceso a Mailpit.

La infraestructura utiliza los siguientes dominios:

| Dominio | Destino |
|---|---|
| tfg2.timothycrittenden.com | Frontend |
| api.tfg.timothycrittenden.com | API Gateway |
| files.tfg2.timothycrittenden.com | MinIO |
| mailpit.tfg2.timothycrittenden.com | Mailpit |

Caddy proporciona terminación TLS y gestiona la obtención
y renovación de los certificados HTTPS.

El acceso a Mailpit se protege mediante autenticación
HTTP básica.

Mailpit se utiliza como receptor de correo de prueba.
No constituye un servicio de entrega de correo real
a destinatarios externos.

## 8. Validación previa

Antes de desplegar:

```bash
bash deploy-stack.sh --validate
```

Para validar la configuración de inicialización:

```bash
bash deploy-stack.sh --validate --bootstrap
```

Estos comandos comprueban:

- Disponibilidad de Docker Swarm.
- Ejecución desde un manager.
- Existencia de los ficheros de configuración.
- Presencia de las variables de entorno obligatorias.
- Existencia de los volúmenes externos.
- Validez de la configuración del stack.

La validación no modifica los servicios existentes.

## 9. Inicialización y restauración del catálogo

ADVERTENCIA: este procedimiento está destinado a una
instalación nueva o a una migración planificada.

No debe ejecutarse sobre una instalación activa que
contenga datos que deban conservarse.

### 9.1. Preparación del catálogo

El catálogo de evaluación puede obtenerse mediante:

```bash
bash download-catalogue.sh
```

Este comando descarga y verifica el catálogo publicado
en GitHub Releases.

En la migración original se utilizó una copia previamente
verificada, transferida al nodo principal.

La copia contiene:

- 18 materiales.
- 252 nodos de contenido.
- 216 recursos multimedia.

No incluye las bases de datos de usuarios ni de aulas.

### 9.2. Arranque de la infraestructura

```bash
bash deploy-stack.sh --bootstrap
```

El modo bootstrap requiere confirmación explícita.

Arranca los componentes de infraestructura y mantiene
sin réplicas los siguientes servicios:

- user-service
- classroom-service
- material-service
- gateway
- frontend
- caddy

Comprobar el estado mediante:

```bash
docker stack services tfg-prod
```

Antes de continuar, debe verificarse que PostgreSQL,
MinIO, Kafka y Kafka Connect están operativos.

### 9.3. Importación del catálogo

Validar las condiciones de importación:

```bash
bash scripts/import-material-swarm.sh --validate \
  backups/material/2026-12-11_123226
```

Realizar la importación:

```bash
bash scripts/import-material-swarm.sh \
  backups/material/2026-12-11_123226
```

El script requiere confirmación mediante la expresión
IMPORT CATALOGUE.

Comprueba que los servicios de aplicación están detenidos,
que la base de datos de materiales se encuentra vacía
y que no existen conectores CDC previamente registrados.

La importación comprende:

1. Restauración de PostgreSQL.
2. Restauración de los objetos almacenados en MinIO.
3. Comprobación de las tablas outbox.
4. Verificación de la correspondencia entre los registros
   de recursos multimedia y los objetos almacenados.

El modo de validación puede crear temporalmente un
servicio auxiliar de MinIO, que posteriormente se elimina.

### 9.4. Inicialización de los esquemas

Iniciar una réplica del servicio de usuarios:

```bash
docker service scale tfg-prod_user-service=1
```

Esperar a que se completen las migraciones de Flyway
y comprobar el estado del servicio.

A continuación:

```bash
docker service scale tfg-prod_classroom-service=1
```

Esperar igualmente a que se completen las migraciones
de la base de datos de aulas.

Detener ambos servicios antes de inicializar CDC:

```bash
docker service scale \
  tfg-prod_user-service=0 \
  tfg-prod_classroom-service=0
```

Comprobar que las tareas se han detenido y que las
tablas outbox de los tres servicios están vacías.

### 9.5. Inicialización de CDC

Registrar los conectores Debezium:

```bash
bash scripts/register-debezium-connectors.sh prod
```

Los conectores monitorizan las tablas outbox mediante
el mecanismo de replicación lógica de PostgreSQL.

Deben comprobarse tanto el estado de los conectores
como el de sus tareas asociadas.

Los tres conectores deben alcanzar el estado RUNNING
antes de continuar.

### 9.6. Arranque ordenado de la aplicación

Iniciar los servicios de usuarios y aulas:

```bash
docker service scale tfg-prod_user-service=1
docker service scale tfg-prod_classroom-service=1
```

Comprobar su disponibilidad y registro en Eureka.

A continuación, iniciar el servicio de materiales:

```bash
docker service scale tfg-prod_material-service=1
```

Una vez disponible, iniciar el API Gateway:

```bash
docker service scale tfg-prod_gateway=1
```

Finalmente, habilitar el frontend y Caddy:

```bash
docker service scale tfg-prod_frontend=1
docker service scale tfg-prod_caddy=1
```

Cada etapa requiere comprobar la disponibilidad de los
servicios antes de pasar a la siguiente.

El procedimiento reproduce el orden de inicialización
utilizado durante la migración original.

El script de importación automatiza las operaciones de
restauración, aunque su ejecución completa en un clúster
nuevo todavía requiere una validación independiente.

## 10. Despliegues posteriores

Para aplicar la configuración completa declarada:

```bash
bash deploy-stack.sh --validate

bash deploy-stack.sh
```

Este procedimiento ejecuta docker stack deploy utilizando
las imágenes y parámetros declarados en la configuración.

Debe tenerse en cuenta que el despliegue completo aplica
también el número de réplicas configurado en el fichero
docker-stack.prod.yml.

No es necesario repetir la restauración del catálogo ni
la inicialización de CDC en cada despliegue.

Antes de actualizar los servicios deben comprobarse:

- Compatibilidad de las migraciones de base de datos.
- Disponibilidad de las imágenes.
- Capacidad de los nodos.
- Estado de los conectores CDC.
- Existencia de copias de seguridad adecuadas.

## 11. Verificación y diagnóstico

Consultar los nodos:

```bash
docker node ls
```

Consultar los servicios:

```bash
docker stack services tfg-prod
```

Consultar las tareas:

```bash
docker stack ps tfg-prod
```

Consultar los registros de un servicio:

```bash
docker service logs --tail 100 tfg-prod_material-service
```

Consultar las réplicas de un servicio:

```bash
docker service ps tfg-prod_material-service
```

Además de estas comprobaciones, deben realizarse pruebas
funcionales desde la interfaz web.

## 12. Diferencias respecto al entorno local

| Aspecto | Local | Producción |
|---|---|---|
| Orquestación | Docker Compose | Docker Swarm |
| Infraestructura | Un equipo | Dos VPS |
| HTTPS | No requerido | Caddy |
| Credenciales | Demostración | Configuración independiente |
| Replicación de servicios | Una instancia | Configurable |
| Inicialización | Automatizada | Semiautomatizada |
| Observabilidad | Prometheus, Grafana, Loki, Tempo y Alloy | No desplegada |

Los dos entornos mantienen configuraciones de despliegue
independientes.

Las cuentas de demostración se crean exclusivamente
durante la inicialización del entorno local.

## 13. Limitaciones y posibles mejoras

La infraestructura implementada permite distribuir
servicios y gestionar su replicación, pero no constituye
una arquitectura de alta disponibilidad completa.

Las principales limitaciones son:

- Existencia de un único nodo manager.
- Persistencia centralizada en el nodo principal.
- Ausencia de replicación de PostgreSQL y MinIO.
- Kafka desplegado con un único broker.
- Ausencia de observabilidad centralizada en producción.
- Gestión de secretos mediante variables de entorno.
- Utilización de Mailpit en lugar de un proveedor SMTP real.
- Inicialización de producción parcialmente manual.
- Restauración de producción automatizada pendiente
  de validación integral en un clúster nuevo.

La replicación de servicios sin estado no elimina los
puntos únicos de fallo asociados a la persistencia.

Estas decisiones responden al alcance del proyecto y
a los recursos disponibles para su despliegue.

