# Cómo se lee y se escribe la pantalla de inicio

Nada de esto está documentado por Apple. Lo implementa `iconos/engine.py`.

## Cómo se llega al aparato

1. **usbmuxd** (`/var/run/usbmuxd`; en Windows `127.0.0.1:27015`). Cabecera de 16 bytes
   little-endian `(longitud, 1, 8, etiqueta)` + plist. `ListDevices`, `ReadPairRecord`,
   `Connect` (el puerto va en orden de red).
2. **lockdownd** (puerto 62078). Longitud de 4 bytes big-endian + plist. `StartSession` con
   `HostID` y `SystemBUID` del registro, TLS con `HostCertificate`/`HostPrivateKey`,
   comprobando que el aparato presenta su `DeviceCertificate`. Luego `GetValue`, `SetValue`,
   `StartService` (devuelve puerto y si va cifrado).
3. **Servicios**, con el mismo formato: `com.apple.mobile.installation_proxy` (`Lookup`) y
   `com.apple.springboardservices`.

## Leer

`getIconState` con `formatVersion: "2"` devuelve `[dock, página1, página2, …]`.

| Elemento | Se reconoce por |
|---|---|
| App | `bundleIdentifier`, `displayIdentifier`, `displayName` |
| Carpeta | `listType: "folder"`, `iconLists` |
| Widget o pila | `iconType: "custom"`, `gridSize`, a veces `elements` |
| Enlace web | `webClipURL` |
| Segundo icono de una app | `iconType: "app"` y `displayIdentifier` distinto de `bundleIdentifier` |

`getHomeScreenIconMetrics` da filas, columnas, huecos del Dock, tamaño de carpeta y páginas
máximas **de ese aparato**.

### Categoría de cada app

`Lookup` en `installation_proxy` con `ReturnAttributes: ["CFBundleIdentifier", "iTunesMetadata"]`. Dentro
viene `genreId`, el género de la App Store (6014 = Juegos). No hace falta internet. Comprobado con iOS
27.3.1: lo traían 194 de 195 apps del usuario; las de Apple del sistema, ninguna. `LSApplicationCategoryType` no llega.
**Ojo:** esa ficha incluye datos de la cuenta de Apple de la persona. Leer solo el género, no guardarla
ni imprimirla.

### Fondo de pantalla

`getWallpaperPreviewImage` con `wallpaperName: "homescreen"` devuelve `pngData`: una **foto de una
página ya montada** (iconos, Dock, globos y hora falsa), no el fondo solo. Los widgets salen vacíos.
`"lockscreen"` da la bloqueada, con el reloj. Comprobado en un iPhone 15 Pro Max con iOS 27.3.1, donde
`getHomeScreenWallpaperPNGData` y `getWallpaperInfo` **no contestan**: usar siempre límite de tiempo.
La app de Mac borra los iconos de esa foto (`Backdrop.swift`).

## Escribir

`setIconState` con **exactamente** `{buttonBar, iconLists, ignored}`.

- `ignored`: todas las apps instaladas (usuario y sistema, incluidas las desinstaladas
  temporalmente, con `ShowPlaceholders`) que no van en pantalla. **Sin esto iOS las añade todas
  al final de la pantalla.**
- iOS a menudo no responde: enviar con límite de tiempo y **releer** para saber si funcionó.
- Con el aparato bloqueado el cambio puede ignorarse sin error.
- Al releer, iOS puede recolocar un widget dentro de su página o mostrar un enlace web que antes
  no listaba. No es un fallo.

## Huecos libres (iOS 18 o posterior)

Según dos proyectos ajenos, `getIconState` no devuelve los huecos en ningún `formatVersion` y
escribir sin más los cierra. Uno ([homescreen-mcp](https://github.com/Justin1491/homescreen-mcp)) dice
poder escribirlos (`listMetadata` → `fixedLocations`), sin documentar el formato; el otro
([iconstate](https://github.com/Jubstaaa/iconstate)) no lo consiguió. **No comprobado aquí.** Las dos
apps avisan antes de escribir.

## Tamaños y desinstalar

`installation_proxy`: `Lookup` con `StaticDiskUsage` y `DynamicDiskUsage` (comprobado con los dos motores; con 195 apps tarda
unos 30 s, así que necesita un límite de tiempo largo). `Uninstall` con `ApplicationIdentifier` manda avisos
hasta `Status: Complete` o `Error` (**sin probar en un aparato real**). Pasa por `Service.uninstall`:
comprueba, guarda la disposición, envía y relee. No tiene vuelta atrás.

## De dónde sale

El formato de escritura (`ignored`, carpetas, respuesta que no llega) se basa en las
observaciones publicadas por [IconShuffle](https://github.com/YakupEmreYerli/IconShuffle) (MIT),
que dice haberlo verificado en un iPhone 15 con iOS 26 y 27. El código de aquí es propio.
