# Pruebas de sistema

## Objetivo

Validar los mecanismos de autenticación y autorización de la
plataforma mediante peticiones HTTP dirigidas al API Gateway,
sobre un entorno de ejecución completo.

## Tecnologías

- Java 21
- JUnit 5
- REST Assured
- Maven Failsafe

## Requisitos previos

- Entorno local desplegado y operativo mediante Docker Compose.
- API Gateway accesible en http://localhost:8080.
- Catálogo de materiales restaurado.
- Usuarios y aulas de demostración inicializados.
- Versiones de los servicios que incorporen las correcciones
  de seguridad.

## Ejecución

Desde la raíz del repositorio:

    mvn -f system-tests/pom.xml clean verify

## Cobertura

| Clase | Casos |
|---|---:|
| AuthenticationIT | 6 |
| RoleAuthorizationIT | 15 |
| ResourceAuthorizationIT | 32 |
| MaterialAdministrationIT | 20 |
| Total | 73 |

Las pruebas comprueban la autenticación, las restricciones
asociadas a los roles de plataforma y el control de acceso
a materiales en función de las asignaciones y pertenencia
a las aulas.

También se verifica la autorización previa a la generación
de URLs prefirmadas y la descarga efectiva de un recurso
multimedia desde MinIO.

## Datos de prueba

Las pruebas utilizan los usuarios de demostración:

- jsmith: estudiante.
- mdoe: docente.
- rjohnson: administrador y docente.

Las pruebas de autorización sobre recursos requieren
las siguientes asignaciones:

| Material | Aula | Rol destinatario |
|---|---:|---|
| 5 | 1 | STUDENT |
| 13 | 1 | TEACHER |
| 6 | 2 | STUDENT |
| 2 | Sin asignación | No aplicable |

El usuario jsmith pertenece a las aulas 1 y 3 como estudiante.
El usuario mdoe pertenece al aula 1 como docente y al aula 2
como estudiante.

Los identificadores de nodos y las claves de almacenamiento
corresponden al catálogo de materiales distribuido con
la aplicación.

Las pruebas no modifican los datos de negocio.

## Informes

Los resultados en formato XML y texto se generan en:

    system-tests/target/failsafe-reports/

## Limitaciones

La suite depende de los datos iniciales de demostración.
Las modificaciones posteriores de las asignaciones o del
catálogo pueden afectar a los resultados.

Las pruebas no constituyen una auditoría exhaustiva de
seguridad ni sustituyen las pruebas de componentes.
