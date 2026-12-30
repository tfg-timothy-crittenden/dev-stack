# Revisiones del código fuente

La entrega utiliza como base la configuración de infraestructura de `v1.0.0-rc.6` y los siguientes commits de los repositorios de la aplicación:

| Componente | Repositorio | Commit |
|---|---|---|
| Usuarios | user-service | `a7ccd1525bcf125c793253ce211d03aba6d85769` |
| Aulas | classroom-service | `6950fb46a9b13d14fc856b53fdadec3463b93f90` |
| Materiales | material-service | `295f6652611502a9096f07c4a8cbbeaf0e49891d` |
| API Gateway | gateway | `feb4419cb22d0d598100d73bf576283c77dc1df4` |
| Frontend | tfg-frontend | `ac83c0bc3339e670396322e48d5cca8e276a3e1c` |
| Eureka | eureka | `dc0777c2abeb345bcc1182360e699db86158189a` |

Los commits de usuarios, aulas, materiales, gateway y frontend se contrastaron con los digests de las imágenes RC6 publicados en los registros de GitHub Actions. En Eureka se utiliza la revisión de la rama principal disponible, sin haber podido verificar independientemente la correspondencia exacta con el digest de RC6.

Las fuentes se exportaron mediante `git archive`, sin incluir el historial de Git ni cambios locales no confirmados. Del frontend se excluyó el directorio histórico `public/audio/` (aproximadamente 526 MB), porque el catálogo de evaluación sirve los recursos multimedia desde MinIO. No se modificó el código de aplicación para esta adaptación.

La configuración de despliegue se adaptó para construir las aplicaciones desde el código fuente y ejecutar la inicialización mediante Docker Compose.
