# IconphoneChos

**Porque ponerte a ordenar 200 iconos en el iPhone, uno por uno, es un coñazo.**

| Estado | Dónde funciona | Hecho con |
| --- | --- | --- |
| 👉🏼⁠👈🏻 A medias | macOS y Windows (pendiente de probar en Windows) | Swift, SwiftUI y Rust |

Se me ocurrió hacer una aplicación para poder organizar la pantalla de inicio del iPhone o del iPad desde el ordenador. En vez de estar arrastrando cada aplicación con el dedo, la idea es ver todas las páginas desde una pantalla más grande, seleccionar las apps que quieras y moverlas de golpe.

También quería poder guardar distintas formas de tener organizados los iconos y cambiarlas cuando me apeteciese, sin tener que volver a ordenar todo cada vez.

[Ver el vídeo de presentación (7 segundos)](video/IconphoneChos-presentacion.mp4)

No tienes que instalar nada en el iPhone ni hacerle jailbreak.

## Qué puedes hacer

- **Organizar los iconos a tu gusto.** Ver todas las páginas, el Dock, las carpetas y los widgets. Seleccionas varios iconos y los mueves juntos.
- **Organizar carpetas y páginas.** Crear carpetas, cambiarles el nombre, mover páginas de sitio y quitar apps de la pantalla de inicio o recuperarlas de la Biblioteca de apps.
- **Buscar aplicaciones.** Si tienes un porrón de apps instaladas y no encuentras una, la buscas por su nombre y te lleva a ella.
- **Ordenarlas automáticamente.** Por nombre, categoría o incluso por el color de los iconos.
- **Guardar distintas configuraciones.** Por ejemplo, una para el trabajo y otra para vacaciones. Puedes guardar y cargar la organización de otro iPhone o iPad, aunque en ese momento no esté conectado.
- **Revisar el desorden.** Te propone dónde colocar las apps nuevas y te ayuda a limpiar carpetas de una sola app, carpetas repetidas, páginas casi vacías e iconos duplicados.
- **Mover o quitar widgets.** De momento no se pueden añadir widgets nuevos desde el ordenador.
- **Ver cuánto ocupan las apps y desinstalarlas.** Ojo con esto, porque desinstalar una app también borra sus datos y no se puede deshacer.
- **Compartir tu organización.** Como imagen o como plantilla que puedas abrir tanto en Mac como en Windows.

Puedes deshacer y rehacer los cambios de organización antes de aplicarlos. Hasta que no le des a **Aplicar**, la pantalla de inicio del dispositivo no cambia. La aplicación también prepara una copia de seguridad antes de cada cambio y vuelve atrás si no lo confirmas; todavía queda probarlo en un dispositivo real.

## Mac y Windows

Me he liado a hacer dos versiones sin librerías de terceros:

| | macOS | Windows |
| --- | --- | --- |
| Hecho con | Swift y SwiftUI (`mac/`) | Rust y una interfaz web local (`windows/`) |
| Para abrirlo | Doble clic en `run.command` | Doble clic en `run.bat` |
| Qué necesitas | Xcode para compilarlo la primera vez | `windows\IconphoneChos.exe` y Dispositivos Apple (Microsoft Store) o iTunes |

La versión nueva de Windows está hecha en Rust, pero **todavía no la he probado en un PC con Windows**. He dejado la antigua en Python (`iconos/`) por si acaso: si `run.bat` no encuentra el ejecutable de Rust, usa esa versión. Para esa necesitas Python 3.11 o posterior.

### Descargarlo para Windows

En [Releases](https://github.com/erchosky/IconphoneChos/releases) tienes una versión de prueba sin firmar. Recuerda que todavía falta probarla en Windows de verdad.

Si quieres compilar el ejecutable tú mismo, necesitas tener [Rust](https://rustup.rs) instalado:

```bash
cd windows
cargo build --release
```

Después puedes abrirlo con `run.bat`. Si estás en un Mac y quieres compilarlo para Windows, tienes más información en el [roadmap](docs/ROADMAP.md).

## Cómo conectarlo al iPhone o iPad

1. La primera vez conecta el dispositivo por cable, desbloquéalo y pulsa **Confiar** cuando te lo pida Apple. En Mac lo hace Finder, y en Windows Dispositivos Apple. Si no tienes esa aplicación en Windows, IconphoneChos te lleva a la Microsoft Store y continúa cuando la instalas.
2. Abre IconphoneChos y pulsa **Buscar aparatos**.
3. Si quieres utilizarlo sin cable después, pulsa **Activar Wi-Fi** mientras lo tienes conectado. A partir de ahí basta con que estén en la misma red.

Cuando vayas a aplicar cambios, deja el iPhone o iPad desbloqueado y con la pantalla encendida.

## Si quieres cotillear sin tocar tu iPhone

También tiene un modo demo para probar la interfaz con dispositivos simulados:

En Mac:

```bash
mac/build/IconphoneChos.app/Contents/MacOS/IconphoneChos --demo
```

Puedes usar `--demo-ipad` para ver cómo sería con un iPad.

Para probar la versión de Rust, incluso desde Mac:

```bash
cd windows
cargo run -- --demo
```

## Cosas que iOS no deja hacer

- Puedo mover o quitar widgets, pero de momento no hay forma conocida de añadir nuevos ni de consultar su contenido desde el ordenador.
- Si quitas una app de la pantalla de inicio, sigue instalada en la Biblioteca de apps. No es lo mismo que desinstalarla.
- Se puede ver el fondo de pantalla, pero no cambiarlo. Tampoco se modifican los modos de concentración.
- iOS no permite leer los huecos que dejas entre iconos. Al aplicar los cambios, esos huecos se cierran y la aplicación te avisa antes.
- Apple no documenta el protocolo que utiliza esta herramienta, así que una actualización de iOS podría hacer que deje de funcionar.

## Cómo va el proyecto

Todavía me queda fregado por delante. Tengo las versiones preparadas y un modo demo, pero **aún no he aplicado cambios en un iPhone o iPad real**. Prefiero dejarlo claro antes que venderos que ya funciona todo perfectamente.

En el [roadmap](docs/ROADMAP.md) tengo apuntado qué está probado y qué falta. Si quieres meterle mano al código, también tienes el [AGENTS.md](AGENTS.md).

## Licencia

Todos los derechos reservados. El código es propio y no utiliza librerías de terceros. Puedes consultar los detalles en [LICENSE](LICENSE) y [THIRD_PARTY.md](THIRD_PARTY.md).
