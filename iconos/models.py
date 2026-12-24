# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Nombres comerciales. Un modelo que no esté aquí funciona igual: solo se ve su código."""

IPHONES = {
    "12,1": "11", "12,3": "11 Pro", "12,5": "11 Pro Max", "12,8": "SE (2.ª gen.)",
    "13,1": "12 mini", "13,2": "12", "13,3": "12 Pro", "13,4": "12 Pro Max",
    "14,2": "13 Pro", "14,3": "13 Pro Max", "14,4": "13 mini", "14,5": "13",
    "14,6": "SE (3.ª gen.)", "14,7": "14", "14,8": "14 Plus",
    "15,2": "14 Pro", "15,3": "14 Pro Max", "15,4": "15", "15,5": "15 Plus",
    "16,1": "15 Pro", "16,2": "15 Pro Max",
    "17,1": "16 Pro", "17,2": "16 Pro Max", "17,3": "16", "17,4": "16 Plus", "17,5": "16e",
    "18,1": "17 Pro", "18,2": "17 Pro Max", "18,3": "17", "18,4": "Air",
}


def model_name(product: str | None) -> str:
    if not product:
        return "Aparato"
    if product.startswith("iPhone") and (name := IPHONES.get(product[6:])):
        return f"iPhone {name}"
    return product
