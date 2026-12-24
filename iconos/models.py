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
    "18,5": "17e", "19,2": "18 Pro", "19,3": "18 Pro Max", "19,4": "Duo", "19,7": "18 Pro Max",
}

# Sacados de la lista de aparatos que trae Xcode.
IPADS = {
    "6,3": "Pro 9,7″", "6,4": "Pro 9,7″", "6,7": "Pro 12,9″", "6,8": "Pro 12,9″", "6,11": "(5.ª gen.)",
    "6,12": "(5.ª gen.)", "7,1": "Pro 12,9″ (2.ª gen.)", "7,2": "Pro 12,9″ (2.ª gen.)", "7,3": "Pro 10,5″",
    "7,4": "Pro 10,5″", "7,5": "(6.ª gen.)", "7,6": "(6.ª gen.)", "7,11": "(7.ª gen.)", "7,12": "(7.ª gen.)",
    "8,1": "Pro 11″", "8,2": "Pro 11″", "8,3": "Pro 11″", "8,4": "Pro 11″", "8,5": "Pro 12,9″ (3.ª gen.)",
    "8,6": "Pro 12,9″ (3.ª gen.)", "8,7": "Pro 12,9″ (3.ª gen.)", "8,8": "Pro 12,9″ (3.ª gen.)",
    "8,9": "Pro 11″ (2.ª gen.)", "8,10": "Pro 11″ (2.ª gen.)", "8,11": "Pro 12,9″ (4.ª gen.)",
    "8,12": "Pro 12,9″ (4.ª gen.)", "11,1": "mini (5.ª gen.)", "11,2": "mini (5.ª gen.)",
    "11,3": "Air (3.ª gen.)", "11,4": "Air (3.ª gen.)", "11,6": "(8.ª gen.)", "11,7": "(8.ª gen.)",
    "12,1": "(9.ª gen.)", "12,2": "(9.ª gen.)", "13,1": "Air (4.ª gen.)", "13,2": "Air (4.ª gen.)",
    "13,4": "Pro 11″ (3.ª gen.)", "13,5": "Pro 11″ (3.ª gen.)", "13,6": "Pro 11″ (3.ª gen.)",
    "13,7": "Pro 11″ (3.ª gen.)", "13,8": "Pro 12,9″ (5.ª gen.)", "13,9": "Pro 12,9″ (5.ª gen.)",
    "13,10": "Pro 12,9″ (5.ª gen.)", "13,11": "Pro 12,9″ (5.ª gen.)", "13,16": "Air (5.ª gen.)",
    "13,17": "Air (5.ª gen.)", "13,18": "(10.ª gen.)", "13,19": "(10.ª gen.)", "14,1": "mini (6.ª gen.)",
    "14,2": "mini (6.ª gen.)", "14,3": "Pro 11″ (4.ª gen.)", "14,4": "Pro 11″ (4.ª gen.)",
    "14,5": "Pro 12,9″ (6.ª gen.)", "14,6": "Pro 12,9″ (6.ª gen.)", "14,8": "Air 11″ (M2)",
    "14,9": "Air 11″ (M2)", "14,10": "Air 13″ (M2)", "14,11": "Air 13″ (M2)", "15,3": "Air 11″ (M3)",
    "15,4": "Air 11″ (M3)", "15,5": "Air 13″ (M3)", "15,6": "Air 13″ (M3)", "15,7": "(A16)", "15,8": "(A16)",
    "16,1": "mini (A17 Pro)", "16,2": "mini (A17 Pro)", "16,3": "Pro 11″ (M4)", "16,4": "Pro 11″ (M4)",
    "16,5": "Pro 13″ (M4)", "16,6": "Pro 13″ (M4)", "16,8": "Air 11″ (M4)", "16,9": "Air 11″ (M4)",
    "16,10": "Air 13″ (M4)", "16,11": "Air 13″ (M4)", "17,1": "Pro 11″ (M5)", "17,2": "Pro 11″ (M5)",
    "17,3": "Pro 13″ (M5)", "17,4": "Pro 13″ (M5)", "19,1": "mini (A20 Pro)", "19,2": "mini (A20 Pro)",
}


def model_name(product: str | None) -> str:
    if not product:
        return "Aparato"
    for family, names in (("iPhone", IPHONES), ("iPad", IPADS)):
        if product.startswith(family) and (name := names.get(product.removeprefix(family))):
            return f"{family} {name}"
    return product
