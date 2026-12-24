# Bibliotecas de terceros

**Ninguna** forma parte de la app. `tests/test_licenses.py` falla si se añade una.

Lo que usa y no viene en este repositorio:

| Qué | De quién | Se reparte con la app |
|---|---|---|
| SwiftUI, Foundation, AppKit, Security | Apple (parte de macOS) | No |
| `/usr/bin/openssl` | Parte de macOS | No |
| Biblioteca estándar de Rust (versión Windows) | Proyecto Rust (MIT o Apache-2.0) | Sí, dentro del `.exe` |
| Funciones de Windows (SChannel, CryptoAPI) y Edge | Microsoft (parte de Windows) | No |
| Arranque y biblioteca de C de `mingw-w64`, si el `.exe` se monta desde Mac | Proyecto mingw-w64 (permisiva) y GCC (con excepción para programas compilados) | Sí, dentro del `.exe` |
| Python (versión anterior, mientras siga) | Python Software Foundation (licencia PSF, permisiva) | No: se instala aparte |
| Controlador de Apple (`usbmuxd`) | Apple (macOS; en Windows, Dispositivos Apple o iTunes) | No |
| `pytest` y Node (`node --test`) | Solo para las pruebas | No |

Al repartir el `.exe` conviene acompañarlo de los avisos de licencia de Rust.
