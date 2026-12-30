# Plataforma web para la práctica guiada de la sección oral del TOEFL

Trabajo de Fin de Grado — Ingeniería Informática, UOC.

Entrega de código fuente y entorno local de evaluación.

## Instalación

Descomprimir el ZIP, iniciar Docker y ejecutar desde el directorio `TFG`:

```bash
docker compose up --build -d
```

Abrir http://localhost:3000 cuando finalice la inicialización.

- [Guía de instalación local](docs/INSTALACION_LOCAL.md)
- [Revisiones del código fuente](SOURCE_REVISIONS.md)
- [Pruebas de sistema](system-tests/README.md)

Las aplicaciones se construyen a partir del código fuente incluido; Docker descarga las dependencias externas y las imágenes de infraestructura. La inicialización del catálogo, los conectores Debezium y los datos de demostración se realiza dentro de contenedores.
