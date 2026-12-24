//! Iconos — Copyright © 2026. Todos los derechos reservados.

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::Arc;
use std::time::{Duration, SystemTime};

use iconos::device::demo::DemoDevice;
use iconos::device::Device;
use iconos::iconcache::{IconCache, LIFETIME};
use iconos::json::Json;
use iconos::layout::{self, AppInfo, Installed, Metrics, Originals};
use iconos::plist::{self, dict, Value};
use iconos::service::Service;

include!("python_plists.rs.inc");

fn temporary(name: &str) -> std::path::PathBuf {
    let folder = std::env::temp_dir().join(format!("iconos-prueba-{name}-{}", iconos::system::token()));
    std::fs::create_dir_all(&folder).unwrap();
    folder
}

// ---------------------------------------------------------------- formatos

#[test]
fn reads_what_python_writes_in_both_formats() {
    let binary = plist::decode(&plist::base64_decode(BINARY).unwrap()).unwrap();
    let xml = plist::decode(&plist::base64_decode(XML).unwrap()).unwrap();
    assert_eq!(binary, xml);
    let d = binary.as_dict().unwrap();
    assert_eq!(d.str("texto"), Some("Teléfono <&> \"x\" 😀"));
    assert_eq!(d.get("entero"), Some(&Value::Int(-5)));
    assert_eq!(d.get("grande"), Some(&Value::Int(1 << 40)));
    assert_eq!(d.array("larga").len(), 300);
    // y lo que escribimos se vuelve a leer igual
    assert_eq!(plist::decode(&plist::encode(&binary)).unwrap(), binary);
}

#[test]
fn broken_files_are_errors_not_crashes() {
    let good = plist::base64_decode(BINARY).unwrap();
    for length in [0, 8, 20, good.len() - 1, good.len() - 40] {
        assert!(plist::decode(&good[..length]).is_err());
    }
    assert!(plist::decode(b"<plist><dict><key>a</key>").is_err());
    assert!(Json::parse("{\"a\":[1,").is_err());
}

#[test]
fn json_round_trip() {
    let text = r#"{"a":[1,-2.5,true,null,"é \"x\"\n"],"b":{}}"#;
    assert_eq!(Json::parse(text).unwrap().text(), text);
    assert_eq!(Json::parse(r#""\ud83d\ude00""#).unwrap(), Json::String("😀".into()));
}

// ---------------------------------------------------------------- reglas (las mismas que en Python y Swift)

fn app(name: &str, display: &str) -> Value {
    dict([("bundleIdentifier", name.into()), ("displayIdentifier", display.into()), ("displayName", name.into())])
}

fn list(items: Vec<Value>) -> Value {
    Value::Array(items)
}

fn state() -> Value {
    let mut second = app("a.mail", "UUID-2");
    if let Value::Dict(d) = &mut second {
        d.set("iconType", "app".into());
    }
    list(vec![
        list(vec![app("a.phone", "a.phone")]),
        list(vec![
            app("a.mail", "a.mail"),
            second,
            dict([("displayIdentifier", "W".into()), ("iconType", "custom".into()), ("gridSize", "medium".into())]),
            dict([("displayIdentifier", "C".into()), ("displayName", "web".into()), ("webClipURL", "https://x".into())]),
            dict([
                ("displayName", "Juegos".into()),
                ("listType", "folder".into()),
                ("iconLists", list(vec![list(vec![app("a.game", "a.game")])])),
                ("campoNuevo", Value::Int(1)),
            ]),
        ]),
    ])
}

fn installed() -> Installed {
    ["a.phone", "a.mail", "a.game", "a.lib"]
        .iter()
        .map(|n| (n.to_string(), AppInfo { name: n.to_string(), hidden: false, removable: true }))
        .collect()
}

fn model() -> (Json, Originals) {
    layout::to_model(&layout::split(&state()).unwrap(), &installed())
}

fn part<'a>(model: &'a mut Json, name: &str) -> &'a mut Vec<Json> {
    let Json::Object(pairs) = model else { panic!() };
    let Json::Array(items) = &mut pairs.iter_mut().find(|(k, _)| k == name).unwrap().1 else { panic!() };
    items
}

fn page(model: &mut Json, number: usize) -> &mut Vec<Json> {
    let Json::Array(items) = &mut part(model, "pages")[number] else { panic!() };
    items
}

#[test]
fn round_trip_keeps_everything_untouched() {
    let (model, originals) = model();
    let screens = layout::build(&model, &originals, &Metrics::default()).unwrap();
    assert_eq!(screens.state(), state());
}

#[test]
fn ignored_lists_only_apps_off_screen() {
    let (model, originals) = model();
    let data = layout::payload(&layout::build(&model, &originals, &Metrics::default()).unwrap(), &installed());
    let d = data.as_dict().unwrap();
    assert_eq!(d.array("ignored"), &[Value::from("a.lib")]);
    assert_eq!(d.0.iter().map(|(k, _)| k.as_str()).collect::<Vec<_>>(), ["buttonBar", "iconLists", "ignored"]);
}

#[test]
fn dangerous_layouts_are_refused() {
    let breakers: [fn(&mut Json); 4] = [
        |m| {
            page(m, 0).remove(0); // perder un icono
        },
        |m| {
            let again = part(m, "dock")[0].clone();
            part(m, "dock").push(again); // duplicar
        },
        |m| {
            let widget = page(m, 0).remove(2);
            part(m, "dock").push(widget);
        },
        |m| {
            let web = page(m, 0).remove(3);
            part(m, "library").push(web);
        },
    ];
    for break_it in breakers {
        let (mut model, originals) = model();
        break_it(&mut model);
        assert!(layout::build(&model, &originals, &Metrics::default()).is_err());
    }
}

#[test]
fn widgets_can_be_removed_and_are_not_recreated() {
    let (mut model, originals) = model();
    let widget = page(&mut model, 0).remove(2);
    part(&mut model, "library").push(widget);
    let after = layout::build(&model, &originals, &Metrics::default()).unwrap();
    assert!(layout::widget_ids(&after).is_empty());
    assert_eq!(layout::recoverable(&layout::split(&state()).unwrap(), &after, None), after);
}

#[test]
fn page_capacity_follows_the_device() {
    let (model, originals) = model();
    let small = Metrics { columns: 2, rows: 2, ..Metrics::default() };
    assert!(layout::build(&model, &originals, &small).is_err());
}

#[test]
fn matches_tolerates_only_widget_moves() {
    let before = layout::split(&state()).unwrap();
    let mut moved = before.clone();
    let widget = moved.pages[0].remove(2);
    moved.pages[0].insert(0, widget);
    assert!(layout::matches(&moved, &before, &before).unwrap());
    let mut swapped = before.clone();
    swapped.pages[0].swap(0, 1);
    assert!(!layout::matches(&swapped, &before, &before).unwrap());
}

// ---------------------------------------------------------------- aplicar y servidor

#[test]
fn bad_write_is_rolled_back() {
    let folder = temporary("vuelta");
    let service = Service::new(true, folder.clone());
    let mut device = DemoDevice::new("x", "x", "iPhone", 4, 6, 4);
    device.break_first_write = true;
    let before = device.read_state().unwrap();
    let device = Arc::new(device);
    service.add_device(device.clone());

    let loaded = service.load("x").unwrap();
    let mut model = loaded.get("model").unwrap().clone();
    part(&mut model, "dock").reverse();
    let result = service.apply("x", &model).unwrap();
    assert_eq!(result.get("ok"), Some(&Json::Bool(false)), "{}", result.text());
    assert_eq!(*device.writes.lock().unwrap(), 2);
    assert_eq!(device.read_state().unwrap(), before);
    assert_eq!(service.backups("x"), [result.get("backup").unwrap().str().unwrap()]);
    std::fs::remove_dir_all(folder).unwrap();
}

#[test]
fn api_apply_restore_and_token() {
    let folder = temporary("api");
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    let port = listener.local_addr().unwrap().port();
    let service = Arc::new(Service::new(true, folder.clone()));
    std::thread::spawn(move || iconos::server::serve(listener, service, "k".into()));

    let call = |path: &str, body: Option<String>, token: &str, host: &str| -> (u16, String) {
        let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
        let body = body.map(|b| ("POST", b)).unwrap_or(("GET", String::new()));
        write!(
            stream,
            "{} {path} HTTP/1.1\r\nHost: {host}\r\nX-Token: {token}\r\nContent-Length: {}\r\n\r\n{}",
            body.0,
            body.1.len(),
            body.1
        )
        .unwrap();
        let mut reply = String::new();
        stream.read_to_string(&mut reply).unwrap();
        let (head, content) = reply.split_once("\r\n\r\n").unwrap();
        (head.split_whitespace().nth(1).unwrap().parse().unwrap(), content.to_string())
    };
    let ask = |path: &str, body: Option<String>| {
        let (status, content) = call(path, body, "k", "127.0.0.1");
        (status, Json::parse(&content).unwrap())
    };

    assert_eq!(call("/api/devices", None, "mala", "127.0.0.1").0, 403);
    assert_eq!(call("/api/devices", None, "k", "evil.example").0, 403);
    assert_eq!(call("/", None, "k", "localhost").0, 200);
    assert_eq!(call("/../service.rs", None, "k", "localhost").0, 404);
    // todo lo que pide la página está dentro del ejecutable
    let page = call("/", None, "k", "localhost").1;
    let scripts: Vec<&str> = page.split("<script src=\"").skip(1).map(|s| s.split('"').next().unwrap()).collect();
    assert_eq!(scripts.len(), 7);
    for file in scripts.into_iter().chain(["style.css"]) {
        assert_eq!(call(&format!("/{file}"), None, "k", "localhost").0, 200, "{file}");
    }
    let devices = ask("/api/devices", None).1;
    for device in devices.list() {
        let serial = device.get("udid").unwrap().str().unwrap();
        let load = || {
            let reply = ask("/api/load", Some(format!("{{\"serial\":\"{serial}\"}}"))).1;
            let model = reply.get("model").unwrap().clone();
            let names: Vec<String> = model
                .get("dock")
                .unwrap()
                .list()
                .iter()
                .map(|k| model.get("items").unwrap().get(k.str().unwrap()).unwrap().get("name").unwrap().text())
                .collect();
            (model, names)
        };
        let (mut model, mut before) = load();
        part(&mut model, "dock").reverse();
        let result = ask("/api/apply", Some(format!("{{\"serial\":\"{serial}\",\"layout\":{}}}", model.text()))).1;
        assert_eq!(result.get("ok"), Some(&Json::Bool(true)), "{}", result.text());
        before.reverse();
        assert_eq!(load().1, before);
        let backup = result.get("backup").unwrap().text();
        let restored = ask("/api/restore", Some(format!("{{\"serial\":\"{serial}\",\"name\":{backup}}}"))).1;
        assert_eq!(restored.get("ok"), Some(&Json::Bool(true)));
    }
    let bad = ask("/api/restore", Some("{\"serial\":\"demo-ipad\",\"name\":\"../x.plist\"}".into()));
    assert_eq!(bad.0, 409);
    std::fs::remove_dir_all(folder).unwrap();
}

// ---------------------------------------------------------------- iconos guardados

#[test]
fn saved_icons_expire_and_follow_the_app_version() {
    let folder = temporary("iconos");
    let cache = IconCache { folder: folder.clone() };
    let now = SystemTime::now();
    cache.write(b"png", "com.ejemplo.app", Some("1"));
    assert_eq!(cache.read("com.ejemplo.app", Some("1"), now).unwrap(), b"png");
    assert!(cache.read("com.ejemplo.app", Some("2"), now).is_none());
    let later = now + LIFETIME + Duration::from_secs(60);
    assert!(cache.read("com.ejemplo.app", Some("1"), later).is_none());
    for bundle in ["com.apple.mobilecal", "../fuera"] {
        cache.write(b"png", bundle, Some("1"));
        assert!(cache.read(bundle, Some("1"), now).is_none());
    }
    cache.write(b"png2", "com.ejemplo.app", Some("2"));
    assert!(cache.read("com.ejemplo.app", Some("1"), now).is_none());
    std::fs::remove_dir_all(folder).unwrap();
}

// ---------------------------------------------------------------- claves

#[test]
fn private_keys_are_unwrapped() {
    // PKCS#8 = { versión, algoritmo, OCTET STRING { PKCS#1 } }
    let pkcs1 = vec![0x30, 0x03, 0x02, 0x01, 0x00];
    let mut wrapped = vec![0x30, 0x0E, 0x02, 0x01, 0x00, 0x30, 0x02, 0x05, 0x00, 0x04, 0x05];
    wrapped.extend(&pkcs1);
    assert_eq!(iconos::tls::pkcs1(wrapped).unwrap(), pkcs1);
    assert_eq!(iconos::tls::pkcs1(pkcs1.clone()).unwrap(), pkcs1);
    assert!(iconos::tls::pkcs1(vec![1, 2, 3]).is_err());
}

// ---------------------------------------------------------------- disposiciones con nombre

use iconos::shelf::{self, Notes, Saved, Shelf};

fn screens(dock: Vec<Value>, pages: Vec<Vec<Value>>) -> layout::Screens {
    layout::Screens { dock, pages }
}

fn known(screens: &layout::Screens, extra: &[&str]) -> (Json, Originals) {
    fn walk(items: &[Value], out: &mut Installed) {
        for item in items {
            let d = item.as_dict().unwrap();
            if let Some(bundle) = d.str("bundleIdentifier") {
                out.insert(bundle.into(), AppInfo { name: bundle.into(), hidden: false, removable: true });
            }
            d.array("iconLists").iter().for_each(|page| walk(page.as_array().unwrap(), out));
        }
    }
    let mut installed = Installed::new();
    walk(&screens.dock, &mut installed);
    screens.pages.iter().for_each(|page| walk(page, &mut installed));
    for bundle in extra {
        installed.insert((*bundle).into(), AppInfo { name: (*bundle).into(), hidden: false, removable: true });
    }
    layout::to_model(screens, &installed)
}

fn one(name: &str) -> Value {
    app(name, name)
}

fn widget() -> Value {
    dict([("displayIdentifier", "W".into()), ("iconType", "custom".into()), ("gridSize", "medium".into())])
}

fn web() -> Value {
    dict([("displayIdentifier", "C".into()), ("displayName", "web".into()), ("webClipURL", "https://x".into())])
}

fn saved(name: &str, from: &layout::Screens, extra: &[&str]) -> Saved {
    let (model, originals) = known(from, extra);
    Saved {
        id: iconos::system::token(),
        name: name.into(),
        date: 820_000_000.0,
        screens: layout::build(&model, &originals, &Metrics::default()).unwrap(),
        library: shelf::library_of(&model, &originals),
        device: String::new(),
    }
}

#[test]
fn a_saved_layout_comes_back_the_same() {
    let root = temporary("disposiciones");
    let folder = dict([
        ("displayName", "Juegos".into()),
        ("listType", "folder".into()),
        ("iconLists", list(vec![list(vec![one("g1"), one("g2")])])),
        ("campoNuevo", Value::Int(1)),
    ]);
    let before = screens(vec![one("d")], vec![vec![widget(), one("a"), folder.clone()], vec![web(), one("b")]]);
    let shelf = Shelf::new(&root, "../raro");
    shelf.save(&saved("Trabajo", &before, &["l"])).unwrap();
    std::fs::write(root.join("layouts").join("___raro").join("roto.plist"), b"no").unwrap();

    let now = screens(vec![one("d")], vec![vec![web(), one("b"), one("a"), widget()], vec![folder]]);
    let (read, originals) = known(&now, &["l"]);
    let all = shelf.all();
    assert_eq!(all.iter().map(|s| s.name.as_str()).collect::<Vec<_>>(), ["Trabajo"]);
    assert_eq!((all[0].date, all[0].library.len()), (820_000_000.0, 1));
    let (model, notes) = shelf::adopt(&all[0], &read, &originals, &Metrics::default()).unwrap();
    assert_eq!(layout::build(&model, &originals, &Metrics::default()).unwrap(), before);
    assert_eq!(notes, Notes::default());

    assert!(shelf.delete("../../otro").is_err());
    shelf.delete(&all[0].id).unwrap();
    assert!(shelf.all().is_empty());
    std::fs::remove_dir_all(root).unwrap();
}

#[test]
fn an_old_layout_never_loses_new_things_nor_invents_old_ones() {
    let old = saved("Antes", &screens(vec![one("d")], vec![vec![widget(), one("a"), one("borrada")]]), &["l"]);
    // Hoy: sin el widget ni «borrada»; «l» está en pantalla y hay una app y una web nuevas
    let now = screens(vec![one("a")], vec![vec![one("d"), one("l"), one("nueva"), web()]]);
    let (read, originals) = known(&now, &[]);
    let (model, notes) = shelf::adopt(&old, &read, &originals, &Metrics::default()).unwrap();
    let built = layout::build(&model, &originals, &Metrics::default()).unwrap();
    assert_eq!(built, screens(vec![one("d")], vec![vec![one("a"), one("nueva"), web()]]));
    assert_eq!(model.get("library").unwrap().list().len(), 1);
    assert_eq!(notes, Notes { missing: 1, widgets: 1, extra: 2 });
}

#[test]
fn layouts_through_the_service() {
    let root = temporary("servicio");
    let service = Service::new(true, root.clone());
    let load = || service.load("demo-iphone").unwrap().get("model").unwrap().clone();
    let first = load();
    assert!(service.save_layout("demo-iphone", "  ", "", &first).is_err());
    service.save_layout("demo-iphone", " Casa ", "", &first).unwrap();
    let mut other = first.clone();
    part(&mut other, "dock").reverse();
    // el mismo nombre actualiza, no duplica
    let again = service.save_layout("demo-iphone", "casa", "", &other).unwrap();
    assert_eq!(again.get("updated"), Some(&Json::Bool(true)));
    let all = service.layouts("demo-iphone", &first).unwrap();
    assert_eq!(all.list().len(), 1);
    assert_eq!(all.list()[0].get("current"), Some(&Json::Bool(false)));
    let id = all.list()[0].get("id").unwrap().str().unwrap().to_string();
    let used = service.use_layout("demo-iphone", &id).unwrap();
    assert_eq!(used.get("model").unwrap().get("dock"), other.get("dock"));
    let now = service.layouts("demo-iphone", &other).unwrap();
    assert_eq!(now.list()[0].get("current"), Some(&Json::Bool(true)));
    service.rename_layout("demo-iphone", &id, "Playa").unwrap();
    assert_eq!(service.layouts("demo-iphone", &other).unwrap().list()[0].get("name").unwrap().str(), Some("Playa"));
    assert!(service.layouts("demo-ipad", &other).is_err(), "sin cargar no hay nada que comparar");
    service.delete_layout("demo-iphone", &id).unwrap();
    assert!(service.use_layout("demo-iphone", &id).is_err());
    assert!(!service.genres("demo-iphone").unwrap().text().contains("null"));
    std::fs::remove_dir_all(root).unwrap();
}

// ---------------------------------------------------------------- otro aparato, plantillas, revisar y desinstalar

fn group(name: &str, apps: &[String]) -> Value {
    let page = list(apps.iter().map(|a| one(a)).collect());
    dict([("displayName", name.into()), ("listType", "folder".into()), ("iconLists", list(vec![page]))])
}

fn sized(id: &str, size: &str) -> Value {
    dict([("displayIdentifier", id.into()), ("iconType", "custom".into()), ("gridSize", size.into())])
}

fn ids(page: &[Value]) -> Vec<&str> {
    page.iter().map(|i| i.as_dict().unwrap()).map(|d| d.str("displayIdentifier").or(d.str("displayName")).unwrap()).collect()
}

#[test]
fn a_layout_from_a_bigger_device_fits_a_smaller_one() {
    let many = |prefix: &str, n: usize| (0..n).map(|i| format!("{prefix}{i}")).collect::<Vec<_>>();
    let apps = |names: &[String]| names.iter().map(|n| one(n)).collect::<Vec<_>>();
    let (loose, inside, dock) = (many("a", 28), many("f", 12), many("d", 6));
    let mut first = vec![sized("del-ipad", "medium"), group("Juegos", &inside)];
    first.extend(apps(&loose[..20]));
    let mut second = apps(&loose[20..]);
    second.push(one("solo-ipad"));
    let ipad = Saved {
        id: String::new(),
        name: "iPad".into(),
        date: 0.0,
        screens: screens(apps(&dock), vec![first, second]),
        library: Default::default(),
        device: "iPad".into(),
    };
    let mut rest = apps(&[loose.clone(), inside, dock[..5].to_vec()].concat());
    let tail = rest.split_off(16);
    rest.insert(0, sized("del-movil", "medium"));
    let (read, originals) = known(&screens(vec![one("d5")], vec![rest, tail]), &[]);

    let metrics = Metrics::default();
    let (model, notes) = shelf::adopt(&ipad, &read, &originals, &metrics).unwrap();
    let built = layout::build(&model, &originals, &metrics).unwrap();
    assert_eq!(ids(&built.dock), ["d0", "d1", "d2", "d3"]);
    assert_eq!(ids(&built.pages[0])[..4], ["del-movil", "d4", "d5", "Juegos"], "lo que no cabe en el Dock va delante");
    let folder = built.pages[0][3].as_dict().unwrap().array("iconLists");
    assert_eq!(folder.iter().map(|p| p.as_array().unwrap().len()).collect::<Vec<_>>(), [9, 3]);
    assert_eq!(notes, Notes { missing: 1, widgets: 1, extra: 0 });
    assert_eq!(shelf::absent(&ipad, &originals), ["solo-ipad"]);
}

#[test]
fn second_icons_match_by_app_but_prefer_the_same_one() {
    let second = |id: &str| app("a", id);
    let page = vec![one("a"), second("UUID-1"), one("b"), second("UUID-2")];
    let before = screens(vec![], vec![page]);
    let same = saved("Igual", &before, &[]);
    let (read, originals) = known(&before, &[]);
    let (model, _) = shelf::adopt(&same, &read, &originals, &Metrics::default()).unwrap();
    assert_eq!(layout::build(&model, &originals, &Metrics::default()).unwrap(), before);
    // En otro aparato el identificador es distinto, pero es la misma app
    let (read, originals) = known(&screens(vec![], vec![vec![one("b"), second("OTRO"), one("a")]]), &[]);
    let (model, notes) = shelf::adopt(&same, &read, &originals, &Metrics::default()).unwrap();
    let built = layout::build(&model, &originals, &Metrics::default()).unwrap();
    assert_eq!(ids(&built.pages[0]), ["a", "OTRO", "b"]);
    assert_eq!(notes, Notes { missing: 1, widgets: 0, extra: 0 });
}

#[test]
fn templates_carry_only_apps_and_folders() {
    use iconos::template;
    let secret = dict([
        ("displayIdentifier", "C".into()),
        ("displayName", "privada".into()),
        ("webClipURL", "https://x/?clave=secreta".into()),
    ]);
    let page = vec![widget(), secret, group("Juegos", &["g".into()]), one("a & <b>")];
    let data = template::encode(&screens(vec![one("d")], vec![page]), "Para compartir");
    let text = String::from_utf8(data.clone()).unwrap();
    assert!(!text.contains("secreta") && !text.contains("privada"));
    let read = template::decode(&data).unwrap();
    assert_eq!(read.name, "Para compartir");
    let expected = screens(vec![one("d")], vec![vec![group("Juegos", &["g".into()]), one("a & <b>")]]);
    assert_eq!(layout::fingerprint(&read.screens), layout::fingerprint(&expected));

    let nested = dict([("folder", "y".into()), ("pages", list(vec![]))]);
    let file = |dock: Vec<Value>, version: i128| {
        plist::encode(&dict([
            ("format", "iconos-plantilla".into()),
            ("version", Value::Int(version)),
            ("dock", list(dock)),
            ("pages", list(vec![])),
        ]))
    };
    let item = |name: &str| dict([("app", "a".into()), ("name", name.into())]);
    assert!(template::decode(&file(vec![item("a")], 1)).is_ok());
    for bad in [
        b"no".to_vec(),
        file(vec![item("a")], 2),
        file(vec![item(&"x".repeat(201))], 1),
        file(vec![item("a"); 3001], 1),
        file(vec![dict([("folder", "x".into()), ("pages", list(vec![list(vec![nested])]))])], 1),
    ] {
        assert!(template::decode(&bad).is_err());
    }
}

#[test]
fn order_travels_between_devices_through_the_service() {
    let root = temporary("traspaso");
    let service = Service::new(true, root.clone());
    let load = |serial: &str| service.load(serial).unwrap().get("model").unwrap().clone();
    let (phone, _) = (load("demo-iphone"), load("demo-ipad"));
    assert!(service.foreign("demo-iphone").list().is_empty());
    service.save_layout("demo-iphone", "Trabajo", "", &phone).unwrap();
    assert!(service.foreign("demo-iphone").list().is_empty(), "las propias no son de otro");
    let foreign = service.foreign("demo-ipad");
    assert_eq!(foreign.list()[0].get("device").unwrap().str(), Some("iPhone de prueba"));
    let id = foreign.list()[0].get("id").unwrap().str().unwrap().to_string();
    let file = service.template("demo-iphone", "Mía", &phone).unwrap().get("file").unwrap().str().unwrap().to_string();
    for (answer, name) in [
        (service.use_layout("demo-ipad", &id).unwrap(), "Trabajo"),
        (service.copy_from("demo-ipad", "demo-iphone").unwrap(), "iPhone de prueba"),
        (service.use_template("demo-ipad", &file).unwrap(), "Mía"),
    ] {
        assert_eq!(answer.get("name").unwrap().str(), Some(name));
        assert_eq!(answer.get("missing").unwrap(), &Json::Number(0.0));
        assert_eq!(answer.get("model").unwrap().get("dock").unwrap().list().len(), 4);
    }
    std::fs::remove_dir_all(root).unwrap();
}

#[test]
fn new_apps_are_announced_until_seen() {
    let root = temporary("nuevas");
    let service = Service::new(true, root.clone());
    let new = || service.load("demo-iphone").unwrap().get("new").unwrap().list().len();
    assert_eq!((new(), new()), (3, 3), "siguen siendo nuevas hasta que se ven");
    service.seen("demo-iphone", &Json::Array(vec!["demo.chat".into()])).unwrap();
    assert_eq!(new(), 1);
    service.seen("demo-iphone", &Json::Null).unwrap();
    assert_eq!(new(), 0);
    std::fs::remove_dir_all(root).unwrap();
}

#[test]
fn uninstalling_is_checked_and_old_backups_still_work() {
    let root = temporary("desinstalar");
    let service = Service::new(true, root.clone());
    let device = service.device("demo-iphone").unwrap();
    let ok = |answer: &Json| answer.get("ok") == Some(&Json::Bool(true));
    let model = service.load("demo-iphone").unwrap().get("model").unwrap().clone();
    assert!(ok(&service.apply("demo-iphone", &model).unwrap()));

    let sizes = service.sizes("demo-iphone").unwrap().list().len();
    assert!(service.uninstall("demo-iphone", "demo.ajustes").is_err(), "las del sistema, no");
    assert!(service.uninstall("demo-iphone", "no.existe").is_err());
    assert_eq!(service.backups("demo-iphone").len(), 1, "si no se hace nada, no hay copia");
    // «Puzzle» estaba sola en su carpeta, que también desaparece
    for bundle in ["demo.safari", "demo.puzzle"] {
        assert!(ok(&service.uninstall("demo-iphone", bundle).unwrap()));
        assert!(!device.installed_apps().unwrap().contains_key(bundle));
        assert!(service.uninstall("demo-iphone", bundle).is_err());
    }
    assert_eq!(service.sizes("demo-iphone").unwrap().list().len(), sizes - 2);
    assert_eq!(service.backups("demo-iphone").len(), 3);

    let oldest = service.backups("demo-iphone").pop().unwrap();
    let restored = service.restore("demo-iphone", &oldest).unwrap();
    assert!(ok(&restored), "{}", restored.text());
    assert!(restored.get("note").unwrap().str().unwrap().contains("2 apps de la copia"));
    let shown = layout::shown_bundles(&layout::split(&device.read_state().unwrap()).unwrap());
    assert!(!shown.contains("demo.safari") && !shown.contains("demo.puzzle"));
    std::fs::remove_dir_all(root).unwrap();
}

#[test]
fn repeated_webs_are_found_by_address() {
    let mut other = web();
    if let Value::Dict(d) = &mut other {
        d.set("displayIdentifier", "C2".into());
    }
    let (_, originals) = known(&screens(vec![], vec![vec![web(), other, one("a")]]), &[]);
    assert_eq!(layout::repeated_webs(&originals), [("web".to_string(), 2)]);
}

#[test]
fn data_from_the_old_name_is_kept() {
    let base = temporary("nombre");
    std::fs::create_dir_all(base.join("Iconos/backups")).unwrap();
    std::fs::write(base.join("Iconos/backups/copia.plist"), b"copia").unwrap();
    for _ in 0..2 {
        // la segunda vez ya no hay nada que mover
        let folder = iconos::service::own_folder(&base);
        assert_eq!(folder, base.join("IconphoneChos"));
        assert_eq!(std::fs::read(folder.join("backups/copia.plist")).unwrap(), b"copia");
    }
    std::fs::remove_dir_all(base).unwrap();
}

#[test]
fn a_missing_apple_service_is_recognised_by_the_interface() {
    let failure = iconos::server::failure(iconos::engine::NO_SERVICE);
    assert_eq!(failure.get("code").unwrap().str(), Some("no-service"));
    assert!(iconos::server::failure("otra cosa").get("code").is_none());
}

#[test]
fn widgets_must_fit_not_only_add_up() {
    let widget = |id: &str, size: &str| {
        dict([("displayIdentifier", id.into()), ("iconType", "custom".into()), ("gridSize", size.into())])
    };
    let items = vec![app("a", "a"), widget("m1", "medium"), widget("m2", "medium"), widget("s", "small")];
    let screens = layout::split(&list(vec![list(vec![]), list(items)])).unwrap();
    let installed: Installed =
        [("a".to_string(), AppInfo { name: "a".into(), hidden: false, removable: true })].into();
    let (model, originals) = layout::to_model(&screens, &installed);
    // 21 casillas de 24, pero el pequeño ocuparía una séptima fila
    assert!(layout::build(&model, &originals, &Metrics::default()).unwrap_err().contains("demasiado llena"));
    // tal como lo dio el aparato, se respeta
    let page = &model.get("pages").unwrap().list()[0];
    let as_read = [layout::signature(page.list())].into();
    assert!(layout::build(&model, &originals, &Metrics { as_read, ..Metrics::default() }).is_ok());
}

#[test]
fn models_have_names() {
    use iconos::models::name;
    assert_eq!(name(Some("iPhone16,2")), "iPhone 15 Pro Max");
    assert_eq!(name(Some("iPad14,1")), "iPad mini (6.ª gen.)");
    assert_eq!(name(Some("iPad16,3")), "iPad Pro 11″ (M4)");
    assert_eq!(name(Some("iPad99,9")), "iPad99,9");
}

// ---------------------------------------------------------------- la conexión se corta al escribir

/// Tras la primera escritura no se deja leer `lost` veces, como un Wi-Fi que se cae.
struct Drops {
    inner: DemoDevice,
    lost: std::sync::atomic::AtomicUsize,
}

impl Drops {
    fn new(lost: usize) -> Arc<Drops> {
        let inner = DemoDevice::new("x", "x", "iPhone", 4, 6, 4);
        Arc::new(Drops { inner, lost: lost.into() })
    }
}

impl Device for Drops {
    fn serial(&self) -> String {
        self.inner.serial()
    }
    fn wifi(&self) -> bool {
        true
    }
    fn info(&self) -> iconos::Result<iconos::device::Info> {
        self.inner.info()
    }
    fn read_state(&self) -> iconos::Result<Value> {
        use std::sync::atomic::Ordering::SeqCst;
        let written = *self.inner.writes.lock().unwrap() > 0;
        let left = self.lost.load(SeqCst);
        if written && left > 0 {
            self.lost.store(left - 1, SeqCst);
            return Err("El aparato no responde".into());
        }
        self.inner.read_state()
    }
    fn metrics(&self) -> iconos::Result<plist::Dict> {
        self.inner.metrics()
    }
    fn installed_apps(&self) -> iconos::Result<Installed> {
        self.inner.installed_apps()
    }
    fn icon(&self, bundle: &str) -> Option<Vec<u8>> {
        self.inner.icon(bundle)
    }
    fn sizes(&self) -> iconos::Result<Vec<iconos::device::AppSize>> {
        self.inner.sizes()
    }
    fn uninstall(&self, bundle: &str) -> iconos::Result<()> {
        self.inner.uninstall(bundle)
    }
    fn write_state(&self, payload: &Value) -> iconos::Result<()> {
        self.inner.write_state(payload)
    }
    fn enable_wifi(&self) -> iconos::Result<()> {
        Ok(())
    }
    fn reset(&self) {}
}

fn apply_reversing_dock(service: &Service) -> Json {
    let loaded = service.load("x").unwrap();
    let mut model = loaded.get("model").unwrap().clone();
    part(&mut model, "dock").reverse();
    service.apply("x", &model).unwrap()
}

#[test]
fn a_dropped_connection_is_still_rolled_back() {
    // seis intentos de comprobar y la lectura de antes de deshacer; luego vuelve
    let folder = temporary("corte-corto");
    let service = Service::new(true, folder.clone());
    let device = Drops::new(7);
    let before = device.read_state().unwrap();
    service.add_device(device.clone());
    let result = apply_reversing_dock(&service);
    assert!(result.text().contains("como estaba"), "{}", result.text());
    assert_eq!(device.read_state().unwrap(), before);
    std::fs::remove_dir_all(folder).unwrap();
}

#[test]
fn a_lost_connection_says_where_the_backup_is() {
    let folder = temporary("corte");
    let service = Service::new(true, folder.clone());
    let device = Drops::new(usize::MAX);
    service.add_device(device.clone());
    let result = apply_reversing_dock(&service);
    assert!(result.text().contains("ATENCIÓN"), "{}", result.text());
    assert_eq!(*device.inner.writes.lock().unwrap(), 2, "se intenta deshacer");
    assert_eq!(service.backups("x").len(), 1);
    // restaurar con el mismo corte tampoco puede perder el aviso
    *device.inner.writes.lock().unwrap() = 0;
    let restored = service.restore("x", &service.backups("x")[0]).unwrap();
    assert!(restored.text().contains("ATENCIÓN"), "{}", restored.text());
    std::fs::remove_dir_all(folder).unwrap();
}
