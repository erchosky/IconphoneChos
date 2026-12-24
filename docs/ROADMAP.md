# Estado y pendiente

## Comprobado (24/12/2026)

- Lectura **por Wi-Fi** en un iPhone 15 Pro Max con iOS 27.3.1: disposición, medidas, apps e
  iconos, con los dos motores. Reconstruir lo leído da un resultado idéntico al original.
- App de Mac con ese iPhone (solo lectura): 11 páginas, Dock, widgets, carpetas y segundos iconos.
- App de Mac **con la interfaz nueva** y aparatos de mentira, con arrastres reales: mover dos iconos a
  otra página, recuadro, crear carpeta, meter y sacar de una carpeta, quitar un widget, Dock, deshacer, zoom,
  flechas, renombrar carpeta, aplicar, restaurar y los avisos al recargar o cerrar con cambios. **Volver a comprobarlo tras cada cambio en el arrastre.**
- App de Mac, con aparatos de mentira: buscar (flechas e ir a una app dentro de una carpeta), ordenar por
  categoría, guardar dos disposiciones, cerrar, abrir y cambiar entre ellas.
- App de Mac con los iconos del iPhone real, **sin aplicar**: ordenar por color y por categoría (de 11 páginas a 3).
- Interfaz nueva de Mac leyendo ese iPhone (sin escribir): páginas, Dock, carpetas, widgets, iconos y fondo real.
- Rendimiento con 267 iconos por Wi-Fi: datos de 1 s a 0,5–0,7 s; iconos de 4 s a 2,4–3,5 s la
  primera vez (8 conexiones) y 0,3–0,8 s las siguientes (guardados). La fluidez de la interfaz
  no se ha medido.
- Pruebas automáticas: `cd mac && swift test` y `uv run pytest`. Hay una de miles de cambios al azar en Mac y otra en la web.

## Versión Windows en Rust (24/12/2026)

- Comprobado **en un Mac**, solo leyendo: el mismo iPhone por Wi-Fi da un modelo idéntico al de
  la versión Python (Dock, páginas, biblioteca, datos) y los mismos iconos.
- **Interfaz nueva**, comprobada en un Mac con el motor de Edge (Chromium): arrastres, carpetas, Dock, Biblioteca,
  widgets, buscar, ordenar, disposiciones, aplicar, teclado, iPad y ventana de 900×600 con aparatos de mentira; y
  leyendo el iPhone real (11 páginas, 267 iconos, fondo y categorías; 1,8 ms por redibujado). Pruebas: `cargo test` y
  `node --test tests/`.
- **Igualada con Mac** (24/12/2026): pasar el orden de otro aparato, plantillas, Revisar, espacio y desinstalar,
  compartir, aviso de huecos, restaurar sin las apps ya desinstaladas y traer los datos de la carpeta antigua
  «Iconos». Comprobado en un Mac con aparatos de mentira; una plantilla de cada versión se abre en la otra; y los
  tamaños, leyendo el iPhone real (195 de 195, 27,5 s). 25 pruebas de Rust y 15 de la interfaz.
- El `.exe` está publicado en GitHub como versión de prueba `v0.1.1` (no va dentro del repositorio).
- El `.exe` de `windows/` se montó el 24/12/2026 e incluye todo lo anterior, el botón de abajo y el repaso de diseño ([DESIGN](DESIGN.md)). **Si cambia `windows/src/` o
  `iconos/web/`, hay que volver a montarlo**: la interfaz va dentro.
- `IconphoneChos.exe` (x86-64, sin DLL aparte) compila, pero **nunca se ha ejecutado**. El
  cifrado de Windows (`src/tls/schannel.rs`) no se ha probado: es lo primero que puede fallar.
- **Si falta «Dispositivos Apple»**, la app ofrece un botón que abre su ficha en la Microsoft Store y mira cada 3 s
  si ya responde el servicio. La pantalla está probada en un Mac fingiendo que falta; abrir la Tienda, no.
- Las herramientas para montarlo siguen instaladas en el Mac hasta que funcione en un PC. Para quitarlas:
  `brew uninstall mingw-w64 libmpc isl mpfr` y `rustup target remove x86_64-pc-windows-gnu`.
- Para volver a montarlo desde un Mac (y luego se pueden borrar, ocupan 1,4 GB):
  `rustup target add x86_64-pc-windows-gnu`, `brew install mingw-w64`, y en `windows/`:
  `CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-gcc cargo build --release
  --target x86_64-pc-windows-gnu`. Copiar el resultado a `windows/IconphoneChos.exe`.

- Tamaño de las apps por Wi-Fi en ese iPhone: 195 de 195, unos 32 s.
- Mac con aparatos de mentira: Revisar, desinstalar, vista para compartir y pasar el orden del iPad.

## Sin comprobar (hacer en este orden)

1. **Escribir en un aparato real.** Primer ensayo: intercambiar dos iconos, aplicar, mirar el
   móvil y restaurar la copia. Solo con permiso explícito de su dueño.
2. Ocultar a la Biblioteca, traer apps desde ella y quitar un widget en un aparato real.
3. Windows: arranque, botón de la Tienda, detección del aparato y Wi-Fi. Mirar también si «Dispositivos Apple»
   tiene que estar abierto para que responda el servicio (puerto 27015); si es así, añadir un botón para abrirlo.
4. iPad real (rejilla apaisada, widgets extragrandes, Dock grande). Y en cualquier aparato, si iOS reparte los widgets
   como la app: en orden y rellenando huecos (`positions` / `Layout.positions`). Con eso se decide qué cabe en una página;
   las que vienen así del aparato se aceptan siempre.
5. iPhone 11 y otros con iOS 26 o anterior.
6. Motor propio por **cable**, y en un ordenador recién autorizado.
7. «Activar Wi-Fi» desde la app.
8. En la app de Mac: mover páginas enteras, el menú del botón derecho, y actualizar, renombrar o eliminar
   una disposición, a mano.
9. **Desinstalar en un aparato real** (borra datos: solo con permiso y con una app que sobre).
10. Guardar la imagen y la plantilla, y abrir una plantilla: desde los diálogos de macOS y, en Windows, desde la
    ventana de Edge (descargas y selector de archivos).
11. Pasar el orden entre dos aparatos reales.

## Ideas para después

- App de Mac firmada y notarizada para pasarla a otras personas.
- Ver los widgets de verdad a partir de capturas de pantalla que haga la persona.
- Windows: quitar la ventana negra de texto que acompaña a la app (de momento ayuda a ver los fallos).

## Qué se puede personalizar (y qué no)

| Cosa | Estado |
|---|---|
| Orden de iconos, Dock, páginas y carpetas | Hecho (sin probar la escritura en un aparato real) |
| Crear y renombrar carpetas; mover páginas enteras | Hecho |
| Quitar apps a la Biblioteca y devolverlas | Hecho (sin probar en real) |
| Quitar widgets | Hecho (sin probar en real). No se pueden recuperar desde el ordenador |
| Añadir widgets nuevos | Parece imposible: iOS solo deja moverlos o quitarlos (según IconShuffle; no comprobado aquí) |
| Ver el contenido real de un widget | No hay forma conocida; se muestra el icono de su app |
| Guardar disposiciones con nombre y cambiar entre ellas | Hecho (aplicarlas en un aparato real, sin probar) |
| Ordenar solo por nombre, categoría o color | Hecho (aplicarlo en un aparato real, sin probar) |
| Pasar el orden a otro aparato, plantillas y Revisar | Hecho (aplicarlo en un aparato real, sin probar) |
| Desinstalar apps | Hecho, con confirmación; sin probar en real |
| Huecos libres entre iconos | No se pueden leer, y al escribir se cierran (ver PROTOCOL) |
| Iconos y nombres a tu gusto | Posible con «enlaces web» mediante un perfil que se acepta en el aparato; sin probar |
| Fondo de pantalla | Se ve el del aparato (comprobado en un iPhone 15 Pro Max); cambiarlo, no se conoce forma sin supervisión |
| Ocultar páginas, modos de concentración, pantalla bloqueada, Centro de control | Este servicio no los ofrece |
