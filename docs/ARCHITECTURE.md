# Arquitectura y decisiones

```
Mac:      SwiftUI ──> Service ──> Device ──> Engine ──> usbmuxd (cable o Wi-Fi) ──> SpringBoard
                        └── Layout / Editor (lógica pura)

Windows:  navegador ──HTTP 127.0.0.1──> server.rs → service.rs → device.rs → engine.rs → usbmuxd
                                                       └── layout.rs, shelf.rs, template.rs (lógica pura)
          store, stage, drag, panels, extras, app (.js) → model.js (mover, ordenar, buscar, revisar)
```

El editor solo maneja **claves** (`i1`, `i2`, `lib:<app>`). Los datos originales de iOS se
guardan aparte; al aplicar se recolocan sin modificarlos y se comprueba que no falte ni se
repita ninguno.

| Decisión | Por qué | Coste |
|---|---|---|
| Ninguna biblioteca de terceros | El código es de quien encargó la app, sin licencias que lo condicionen | Lo que Apple cambie lo arreglamos nosotros |
| Mac en Swift | Ventana nativa y solo cosas de Apple | La lógica está en Swift y en Rust y hay que mantenerlas iguales |
| Windows en Rust, sin `crates` | Un solo `.exe` sin instalar nada más (salvo lo de Apple) | Lectores de plist y JSON y cifrado escritos a mano; la ventana es la de Edge |
| El `.exe` no lleva dentro «Dispositivos Apple»: abre su ficha en la Tienda | La licencia de iTunes prohíbe repartirlo (la de Dispositivos Apple no se ha encontrado); así, además, se actualiza solo | Un paso más la primera vez |
| La autorización la hacen Finder / Dispositivos Apple | No creamos ni guardamos claves; menos código delicado | Hace falta tenerlos (en Windows, instalarlos) |
| Iconos guardados en el ordenador (`IconCache`) | Son unos 20 MB: bajarlos cada vez tardaba 4 s por Wi-Fi | Un icono cambiado desde la propia app puede tardar hasta 7 días en verse; borrar la caché lo arregla |
| Sin app en el iPhone | iOS no permite que una app mueva iconos de otras | Hace falta un ordenador |

En Mac, TLS se hace con SecureTransport (antiguo pero incluido en macOS) y el `openssl` del
sistema empaqueta la identidad del registro de emparejamiento en memoria.

En Windows el cifrado es SChannel. No sabe usar una clave que solo esté en memoria, así que la
clave del registro de emparejamiento se guarda en el almacén de claves del usuario
(contenedor `Iconos-<HostID>`); es la misma que Apple ya deja en ese ordenador.

**Origen del motor:** escrito para este proyecto a partir de cómo funciona el protocolo, sin
copiar código. Durante el desarrollo se consultó `pymobiledevice3` (GPL) y se usó una vez para
comprobar que ambos leían lo mismo. No fue una «sala limpia» formal: si se va a comercializar,
que lo valore un abogado.
