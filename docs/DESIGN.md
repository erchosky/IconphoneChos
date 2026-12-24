# Diseño visual

La app de **Mac** (`mac/Sources/Iconos/`) es la referencia. La de **Windows** (`iconos/web/`) copia sus
medidas, su reparto y su movimiento; un cambio de aspecto va en las dos.

| Mac | Windows (web) |
|---|---|
| `Store.swift`, `Store+Tools.swift` | `store.js` |
| `BoardMap.swift` | `boardMap`, `dockMap`, `folderMap`, `libraryMap` en `stage.js` (mismos números) |
| `Drag.swift` | `drag.js` (mismas esperas: 70 ms para el hueco, 450 ms para crear carpeta, 900 ms para abrirla) |
| `Editor.swift`, `Arrange.swift`, `Cleanup.swift`, `Backdrop.swift` | `model.js` |
| `StageView`, `Panels`, `Tools`, `ContentView` | `stage.js` (dibujo), `panels.js` (menús, hojas y paneles) y `app.js` (teclado) |
| `Extras.swift` (revisar, espacio, compartir) | `drawReview` en `panels.js`; `showSpace`, `showShare` y `sharePicture` en `extras.js` |
| Cristal del sistema | `.glass` en `style.css` (desenfoque + brillo en el borde) |
| Muelle 0,36 / 0,82 | `--spring` en `style.css`, calculado con esos números |

En la web los iconos se reutilizan por clave (`Layer`): al cambiar su posición, el navegador los anima solo.
Los símbolos son dibujos propios: los de Apple (SF Symbols) no se pueden usar en Windows.

## Mac: cómo está hecha la interfaz

La idea: que la ventana **sea** la pantalla del iPhone, no una tabla de botones sobre él.

| Archivo | Qué hace |
|---|---|
| `StageView.swift` | El lienzo: páginas, zoom, teclado. Calcula la geometría y la reparte |
| `BoardMap.swift` | Dónde va cada icono (páginas, Dock, carpeta, Biblioteca). Solo números |
| `Drag.swift` | Un único gesto: clic, arrastrar, recuadro. Enseña el resultado **antes** de soltar |
| `TileView.swift`, `Look.swift` | Cómo se dibuja un icono, el fondo y el cristal |
| `Panels.swift` | Dock, barra de selección, avisos, Biblioteca, carpeta |
| `Tools.swift` | Buscar, ordenar solo y disposiciones guardadas |
| `Extras.swift` | Revisar, de otro aparato, espacio y compartir |
| `ContentView.swift` | Barra de herramientas nativa y hoja de aplicar / restaurar |
| `Store.swift`, `Store+Tools.swift` | Estado, deshacer y escritura; herramientas. No dibujan |

Decisiones y su porqué:

- **El gesto es del lienzo, no de cada icono.** Si fuera del icono, al cambiar de página
  desaparecería su vista y el arrastre se cortaría.
- **Durante el arrastre se usa la lógica real** (`Editor.move`) sobre una copia. Lo que se ve es
  exactamente lo que quedará, incluido lo que pasa a la página siguiente.
- **Quieto sobre un icono → carpeta; de paso → solo recoloca.** Si no, se crearían carpetas sin querer.
- **Aplicar y Restaurar piden confirmación siempre**, con el resumen de lo que cambia. Recargar,
  cambiar de aparato o cerrar con cambios pendientes también pregunta.
- **Ordenar y usar una disposición solo cambian el lienzo.** Se revisa, se deshace o se aplica como
  cualquier otro cambio. Ordenar deja por defecto la página 1 como está y respeta Dock, widgets y carpetas.
- **Una disposición antigua nunca pierde nada**: lo instalado después va al final, y lo que ya no existe
  se avisa. Se guarda en `Application Support/IconphoneChos/layouts`, solo en este ordenador.
- **`build.sh` corrige el SDK con `vtool`.** SwiftPM apunta el mínimo (macOS 15) y entonces macOS
  dibuja la app con el aspecto antiguo, sin cristal. No quitar esa línea.
- **El fondo es el del aparato.** iOS solo da una foto con los iconos puestos; `Backdrop.swift` los borra
  y rellena los huecos. Sale algo desenfocado, y con fondos muy detallados se rinde y se usa el nuestro.
  Vive solo en memoria: puede ser una foto personal, así que no se guarda en disco.
- Los dibujos de los iconos de **prueba** son SF Symbols de Apple. No usarlos en el icono de la app
  ni en su publicidad (lo prohíbe su licencia). El icono de la app sale de `mac/Tools/AppIcon.swift`.

## Auditoría de la interfaz web (24/12/2026)

| Problema | Por qué molestaba | Qué se hizo |
|---|---|---|
| 14 controles con la misma caja, siempre visibles | Si todo pesa igual, nada destaca: el ojo tiene que leerlo todo para encontrar algo | Los botones son texto o símbolo sin caja. Solo la acción principal lleva relleno |
| «Crear carpeta», «Mover a», «Quitar» estaban siempre, aun sin nada marcado | Ofrecían acciones imposibles y gastaban una fila entera | Barra que aparece solo al marcar iconos, junto a ellos |
| Cajas dentro de cajas: tarjeta con borde, botones con borde, icono marcado con otro borde | Los bordes compiten con los iconos, que son lo importante | Una sola superficie por página, sin bordes. La marca va en el propio icono, como en iOS |
| El Dock arriba y a todo lo ancho | En el iPhone está abajo; había que traducir mentalmente | Abajo, centrado, sin nombres y siempre a la vista para soltar iconos |
| «Aplicar» era igual de azul con y sin cambios (solo más pálido) | No se sabía si quedaba algo pendiente | Apagado sin cambios; azul en cuanto hay algo que escribir |
| Buscar, Recargar y Copias al mismo nivel que Aplicar | Se usan de vez en cuando | Menú «⋯» |
| Título del aparato metido en un desplegable | Es lo que dice *de quién* es la pantalla | Es el título; sigue siendo un desplegable al pulsarlo |
| Colores de relleno con luz desigual (verdes sucios, morados fuertes) | Unos iconos gritaban más que otros | Misma luz e intensidad para todos; solo cambia el tono |
| Avisos en una línea gris fija | Un error importante se leía igual que una pista | Aviso flotante: las pistas se van solas, los errores se quedan |

## Reglas para no volver atrás

1. **Lo colorido son los iconos.** La interfaz es neutra.
2. **El azul significa dos cosas:** seleccionado, o acción principal. Nada más. Como mucho un
   botón relleno por zona.
3. **Un botón nuevo no lleva borde ni caja.** Antes de añadirlo arriba, preguntarse si solo
   sirve con algo marcado (barra de selección), si es de una página (junto a su título, sale al
   pasar el ratón) o si se usa poco (menú «⋯»).
4. **Una superficie por cosa.** Nunca una tarjeta dentro de otra; separar con espacio.
5. **Una sola escala de letra**, con los mismos nombres en las dos apps (`Typo` en `Look.swift`, `--t-…` en
   `style.css`): grande 26, título 20, encabezado 15, normal 13 y pequeño 12. No escribir tamaños sueltos.
   Los nombres de los iconos van aparte: crecen con el zoom.
6. **Sin tamaños fijos de aparato.** Columnas, filas y Dock salen de lo que diga el aparato.
7. Claro y oscuro se cambian juntos (web: al principio de `style.css`; Mac: `Look.swift`).
8. **El movimiento explica:** cada cosa sale de donde nace (la carpeta, de su icono) y llega a donde
   va. Respetar «Reducir movimiento».

9. **Las herramientas llevan palabra** («Ordenar», «Revisar», «Guardadas»). Solo dibujo para lo que todo el mundo
   conoce: deshacer, buscar, «⋯».
10. **Un aviso ofrece lo que viene después** («Deshacer», «Revisar»), en vez de explicar un atajo de teclado.
11. **El naranja, solo para lo que no tiene vuelta atrás.** Si todo avisa, nada avisa.

## Repaso de experiencia de uso (24/12/2026, igual en Mac y Windows)

| Qué fallaba | Qué se hizo |
|---|---|
| Siete botones iguales, solo con dibujo | Tres grupos: deshacer · herramientas con palabra · ver. Sin aparato no se enseñan |
| «Aplicar» no decía si había algo pendiente | «Sin cambios» o «Aplicar 3 cambios»; «Descartar cambios» en «⋯», que también se puede deshacer |
| Quitar una app la hacía desaparecer sin explicación | Aviso que dice dónde está, con «Deshacer» |
| Sin aparato: un párrafo y buscar a mano | Tres pasos numerados, y la app mira cada 3 s y sigue sola |
| Quien no conocía la app no sabía por dónde empezar | Una pista bajo las páginas que se va con el primer clic |
| Arrepentirse tras aplicar obligaba a buscar la copia | «Volver a la anterior» en la misma hoja |
| Dos avisos naranjas en cada escritura | Uno neutro; naranja solo si se quitan widgets |
| «Disposiciones», «Biblioteca y quitados», «Recargar» | «Guardadas», «Biblioteca», «Volver a leer el aparato» |
| «Nueva página» pesaba como una página | Solo el contorno |

## Fluidez

Mac, con 385 iconos (`--demo-big`), mediana por cambio. Para ir fluido hay que bajar de 16 ms:

| | Antes | Después |
|---|---|---|
| Paso de arrastre | 18,6 ms | 4,9 ms |
| Elegir un icono | 24,5 ms | 6,9 ms |
| Mover de verdad | 30,4 ms | 14,0 ms |
| Zoom | 56,4 ms | 20,4 ms |

Lo que contaba no era nuestro código (un 5 % del tiempo), sino que SwiftUI mantuviera vivos los iconos de todas las
páginas. Por eso `StageView` solo dibuja lo visible y un margen, y `TileCell` lleva **dentro** el menú y la
accesibilidad: puestos por fuera, cada aviso rehacía todos los iconos. La web tarda 1,3 ms por redibujado y 1,9 por
paso de arrastre con 390 iconos, medido en un Mac.

## Pendiente de diseño

- Web: sin comprobar en Windows.
- Mac: sin comprobar en macOS 15 (usa el material clásico en vez de cristal) ni con VoiceOver.
- Mac: la barra con palabras no se ha mirado con la ventana en su ancho mínimo (900). El tiempo de la tarjeta gráfica no está medido.
