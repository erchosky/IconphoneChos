# Guía para agentes (y personas) que toquen este proyecto

La app se llama **IconphoneChos**. Por dentro, carpetas y módulos conservan el nombre antiguo
(`iconos/`, `IconosCore`): no hace falta cambiarlos, y nadie que la use los ve.

## La misión

App de escritorio para **Windows y Mac** que permite a alguien con un **iPhone o iPad** ver y
reordenar su pantalla de inicio cómodamente, sin ir icono por icono en el aparato.

Lo que pidió quien la encargó:

- Que valga para **todos** los iPhone (del 11 en adelante, normales, Pro y Pro Max) y los iPad
  (Air, Pro…). **Nunca poner tamaños fijos**: se preguntan al aparato.
- Preferiblemente por **Wi-Fi** en la red local; el cable como primera autorización y respaldo.
- Prioridad de la primera versión: **editor visual** con selección múltiple y arrastrar.
- Uso personal y para conocidos.
- **Motor propio** y **ninguna biblioteca de terceros**: que todo el código sea suyo.
- En Mac, app nativa en **Swift**. En Windows, **Rust** (`windows/`).
- Muy **personalizable**: todas las páginas, carpetas y widgets; poner y quitar todo lo que iOS
  permita (tabla en [docs/ROADMAP.md](docs/ROADMAP.md)).
- Dejar la documentación clara para que cualquier IA entienda el objetivo.

## Cómo hablarle a quien lo encarga

En **español**, con palabras sencillas, explicando el **porqué** de cada recomendación para que
aprenda, y diciendo claramente lo que **no** se ha podido comprobar.

## Reglas que no se saltan

1. **No escribir en un aparato real sin permiso explícito** en ese momento. Leer está bien.
   Para desarrollar, `uv run iconos --demo` (web) o la app de Mac con `--demo`.
2. Toda escritura pasa por `Service::write` (Rust), `Service.write` (Swift) o `Service._write` (Python): copia → escribir → releer → deshacer. Sin atajos.
3. Mandar siempre `ignored` (ver [docs/PROTOCOL.md](docs/PROTOCOL.md)).
4. No reconstruir elementos de iOS de cero; moverlos tal cual vienen.
5. Las copias `.plist` y la carpeta de iconos guardados revelan las apps de una persona: no subirlas
   ni pegarlas fuera.
6. El servidor local solo escucha en `127.0.0.1` y exige clave. No abrirlo a la red.
7. **No añadir bibliotecas de terceros** ni copiar código de `pymobiledevice3` o
   `libimobiledevice`. `tests/test_licenses.py` lo vigila.
8. La lógica está en Rust y en Swift (y en Python mientras siga): un cambio de reglas va en todas,
   con su prueba en cada lado.
9. La versión Python se borra solo cuando la de Rust se haya probado en un Windows real. Al
   hacerlo, mover `iconos/web/` a `windows/web/` (Rust la mete dentro del ejecutable).

## Mapa

**Mac (Swift, `mac/`)**: `cd mac && swift test`, y `./build.sh` monta la app.

| Archivo | Qué hace |
|---|---|
| `Sources/IconosCore/Layout.swift`, `Editor.swift` | Lógica pura: modelo, movimientos, validación, payload |
| `Sources/IconosCore/Arrange.swift`, `SavedLayout.swift` | Ordenar solo (nombre, categoría, color) y disposiciones con nombre |
| `Sources/IconosCore/Engine.swift`, `Socket.swift`, `Plist.swift` | **Motor propio**: usbmuxd, lockdownd, TLS |
| `Sources/IconosCore/Device.swift`, `IconCache.swift`, `Backdrop.swift`, `Service.swift`, `Demo.swift` | Aparato, aplicar y copias, aparatos de mentira |
| `Sources/IconosCore/Template.swift`, `Cleanup.swift`, `Change.swift` | Plantillas para compartir; revisar y apps nuevas; resumen de cambios |
| `Sources/Iconos/` | Interfaz SwiftUI (detalle en [DESIGN](docs/DESIGN.md)) |

**Windows (Rust sin dependencias, `windows/`)**: `cd windows && cargo test`. En un Mac también
arranca (`cargo run`) y habla con el aparato, usando el cifrado de macOS solo para probar.

| Archivo | Qué hace |
|---|---|
| `src/layout.rs` | Lógica pura: modelo del editor, validación, payload, comparación |
| `src/shelf.rs`, `template.rs`, `known.rs` | Disposiciones con nombre, plantillas y apps ya vistas (mismos archivos que en Mac) |
| `src/engine.rs`, `src/plist.rs`, `src/json.rs` | **Motor propio**: usbmuxd, lockdownd, formatos |
| `src/tls/schannel.rs` | Cifrado de Windows. `securetransport.rs` es solo para probar en Mac |
| `src/device.rs`, `iconcache.rs`, `models.rs` | Aparato, iconos guardados, aparatos de mentira |
| `src/service.rs`, `server.rs`, `system.rs`, `main.rs` | Aplicar, copias y desinstalar, servidor local, arranque |

**Versión anterior (Python, `iconos/`)**: `uv run pytest`. Su carpeta `web/` es la interfaz que
usa también la de Rust.

| Archivo | Qué hace |
|---|---|
| `layout.py` | Lógica pura: modelo del editor, validación, payload, comparación |
| `engine.py` | **Motor propio**: usbmuxd, lockdownd, TLS y servicios |
| `device.py` | Operaciones sobre el aparato (leer, escribir, iconos) |
| `iconcache.py` | Iconos guardados en el ordenador (caduca a los 7 días o al actualizar la app) |
| `models.py` | Nombres comerciales de los modelos |
| `service.py` | Cargar, aplicar, copias, vuelta atrás |
| `server.py` | API local (servidor de la biblioteca estándar) |
| `demo.py` | iPhone y iPad de mentira |
| `web/model.js` | Lógica pura de la interfaz: mover, ordenar, buscar, revisar, limpiar el fondo. `node --test tests/` |
| `web/store.js`, `stage.js`, `drag.js`, `panels.js`, `extras.js`, `app.js` | La interfaz, repartida como la de Mac. Se cargan en ese orden (ver `store.js`); un archivo nuevo hay que añadirlo a `index.html`, `server.rs` y `server.py` |
| `web/style.css`, `index.html` | Aspecto y estructura (detalle en [DESIGN](docs/DESIGN.md)) |

Más: [arquitectura y decisiones](docs/ARCHITECTURE.md) · [diseño visual](docs/DESIGN.md) (leer antes de tocar cualquier interfaz) · [protocolo](docs/PROTOCOL.md) ·
[pendiente](docs/ROADMAP.md)
