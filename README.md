# IconphoneChos

Ordena la pantalla de inicio de un iPhone o iPad desde un Mac o un PC con Windows, moviendo
muchos iconos a la vez en lugar de uno por uno en el móvil.

[Vídeo de presentación (7 segundos)](video/IconphoneChos-presentacion.mp4)

- Ves todas las páginas, el Dock, las carpetas y los widgets.
- Seleccionas varios iconos y los arrastras juntos.
- Creas y renombras carpetas, quitas apps a la Biblioteca y las devuelves, y cambias páginas de sitio.
- Buscas una app y te lleva a ella.
- Ordenas todo solo, por nombre, categoría o color.
- Guardas disposiciones con nombre («Trabajo», «Vacaciones») y cambias entre ellas.
- Quitas widgets (ojo: desde el ordenador no se pueden volver a añadir).
- Pasas el orden de otro aparato, esté conectado o guardado.
- **Revisar** propone sitio a las apps nuevas y limpia carpetas de una app, carpetas repetidas,
  páginas casi vacías e iconos dobles.
- Ves cuánto ocupa cada app y la desinstalas (borra sus datos y no se puede deshacer).
- Compartes tu pantalla como imagen o como plantilla, que se abre igual en Mac y en Windows.
- Deshacer y rehacer antes de aplicar. Nada cambia en el aparato hasta pulsar **Aplicar**.
- Copia de seguridad automática antes de cada cambio, y vuelta atrás si no se confirma.

No se instala nada en el iPhone ni hace falta jailbreak.

## Dos versiones, sin bibliotecas de terceros

| | Mac | Windows |
|---|---|---|
| Hecha con | Swift y SwiftUI (`mac/`) | Rust (`windows/`) y una página web local |
| Para arrancar | Doble clic en `run.command` | Doble clic en `run.bat` |
| Hace falta | Xcode (compila la app la primera vez) | `windows\IconphoneChos.exe` y **Dispositivos Apple** (Microsoft Store) o iTunes |

**La versión en Rust todavía no se ha probado en un Windows.** Hasta entonces se conserva la
anterior en Python (`iconos/`): `run.bat` la usa si no encuentra `windows\IconphoneChos.exe`, y para ella
hace falta Python 3.11 o más.

**Descarga para Windows:** en [Releases](https://github.com/erchosky/IconphoneChos/releases) hay una versión de
prueba, sin firmar y todavía sin probar en un PC. Para montar el `.exe` en Windows por tu cuenta, con [Rust](https://rustup.rs) instalado:
`cd windows` y `cargo build --release`; después `run.bat` lo encuentra solo. Desde un Mac, ver
[docs/ROADMAP.md](docs/ROADMAP.md).

Para probar sin riesgo, con aparatos de mentira:

- Mac: `mac/build/IconphoneChos.app/Contents/MacOS/IconphoneChos --demo` (o `--demo-ipad`).
- Versión de Windows (también corre en un Mac para probarla): `cd windows && cargo run -- --demo`.

## La primera vez

1. Conecta el aparato por **cable**, desbloquéalo y pulsa **Confiar**. En Mac te lo pide Finder;
   en Windows, la app Dispositivos Apple (si falta, IconphoneChos te lleva a ella en la Microsoft
   Store y sigue sola cuando esté instalada). IconphoneChos no crea esa autorización: usa la de Apple.
2. Abre IconphoneChos y pulsa **Buscar aparatos**.
3. Con el cable puesto, pulsa **Activar Wi-Fi**. Desde entonces basta con estar en la misma red.

Al aplicar cambios, deja el aparato **desbloqueado y con la pantalla encendida**.

## Límites (los pone iOS)

- Los widgets se pueden mover y quitar. No se conoce forma de añadir uno nuevo ni de ver su
  contenido desde el ordenador.
- Las apps quitadas de la pantalla siguen instaladas, en la Biblioteca de apps.
- El fondo de pantalla se ve, pero no se puede cambiar. Los modos de concentración no se tocan.
- **Huecos libres:** iOS no deja leerlos desde el ordenador, así que al aplicar se cierran los que
  hayas dejado. La app lo avisa antes de escribir.
- El protocolo no está documentado por Apple: una actualización de iOS puede romperlo.

## Estado

**Todavía no se ha escrito nada en un aparato real.** Ver [docs/ROADMAP.md](docs/ROADMAP.md):
qué está probado de verdad y qué falta.
Para trabajar en el código (personas o IAs): [AGENTS.md](AGENTS.md).

## Licencia

Todos los derechos reservados (ver [LICENSE](LICENSE)). El código es propio y no incluye
bibliotecas de terceros ([THIRD_PARTY.md](THIRD_PARTY.md)), así que no hay ninguna licencia que
obligue a publicarlo.

Esto no es asesoramiento legal. Si algún día la vendes, que la revise un abogado.
