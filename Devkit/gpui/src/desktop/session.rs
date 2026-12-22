use safer_ffi::prelude::*;
use std::{
    collections::{HashMap, HashSet},
    num::NonZeroU32,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
};
use zbus::{
    blocking::{Connection, MessageIterator, connection::Builder, fdo::DBusProxy},
    message::{Message, Type},
    zvariant::{OwnedFd, OwnedObjectPath, OwnedValue, Value},
};

const LOGIN: &str = "org.freedesktop.login1";
const LOGIN_PATH: &str = "/org/freedesktop/login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
const SESSION: &str = "org.freedesktop.login1.Session";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const FREEDESKTOP_SAVER: &str = "org.freedesktop.ScreenSaver";
const GNOME_SAVER: &str = "org.gnome.ScreenSaver";
const DISPLAY: &str = "org.gnome.Mutter.DisplayConfig";
const DISPLAY_PATH: &str = "/org/gnome/Mutter/DisplayConfig";
const BODY_LIMIT: usize = 1 << 20;

const SLEEPING: u32 = 1;
const ACTIVE: u32 = 2;
const LOCKED: u32 = 3;
const SCREEN_SAVER: u32 = 4;
const DISPLAYS_ASLEEP: u32 = 5;
const LOGIN_LOST: u32 = 6;
const SCREEN_SAVER_LOST: u32 = 7;
const DISPLAY_LOST: u32 = 8;
type Event = extern "C" fn(u32, u32, u32, char_p::Raw);

#[derive(Clone, Copy, PartialEq)]
enum Pending {
    SessionByPid,
    SessionById,
    SessionProperties,
    Inhibitor,
    ScreenSaverActive(usize),
    DisplayPower,
}

struct System {
    connection: Connection,
    pending: HashMap<NonZeroU32, Pending>,
    owner: String,
    session_path: Option<String>,
    inhibitor: Option<OwnedFd>,
    inhibitor_wanted: bool,
    inhibitor_pending: bool,
    sleeping: bool,
    acknowledgements: HashSet<u32>,
    locked: bool,
}

struct Saver {
    name: &'static str,
    path: &'static str,
    owner: String,
    active: Option<bool>,
}

struct Desktop {
    connection: Connection,
    pending: HashMap<NonZeroU32, Pending>,
    savers: [Saver; 2],
    saver_active: bool,
    saver_present: bool,
    display_owner: String,
}

struct Session {
    event: Event,
    system: Option<System>,
    desktop: Option<Desktop>,
    next_acknowledgement: u32,
}

static SESSION_EVENTS: Mutex<Option<Session>> = Mutex::new(None);
static DELIVERY: Mutex<()> = Mutex::new(());

fn lock() -> MutexGuard<'static, Option<Session>> {
    SESSION_EVENTS.lock().unwrap_or_else(PoisonError::into_inner)
}

fn emit(event: Event, kind: u32, id: u32, code: u32) {
    let _delivery = DELIVERY.lock().unwrap_or_else(PoisonError::into_inner);
    if let Ok(text) = char_p::Box::try_from(String::new()) {
        event(kind, id, code, text.as_ref().into());
    }
}

fn bounded(message: &Message) -> bool {
    message.body().data().len() <= BODY_LIMIT
}

fn sender(message: &Message) -> String {
    message.header().sender().map(|name| name.to_string()).unwrap_or_default()
}

fn request<B: serde::Serialize + zbus::zvariant::DynamicType>(
    connection: &Connection,
    pending: &mut HashMap<NonZeroU32, Pending>,
    destination: &str,
    path: &str,
    interface: &str,
    member: &str,
    body: &B,
    purpose: Pending,
) -> bool {
    let message = Message::method_call(path, member)
        .and_then(|call| call.destination(destination))
        .and_then(|call| call.interface(interface))
        .and_then(|call| call.build(body));
    let Ok(message) = message else { return false };
    let serial = message.primary_header().serial_num();
    pending.insert(serial, purpose);
    if connection.send(&message).is_ok() {
        return true;
    }
    pending.remove(&serial);
    false
}

fn boolean(value: &OwnedValue) -> Option<bool> {
    bool::try_from(value.try_clone().ok()?).ok()
}

fn flag(code: bool) -> u32 {
    code as u32
}

impl System {
    fn request_session(&mut self) {
        if self.owner.is_empty() {
            return;
        }
        request(
            &self.connection,
            &mut self.pending,
            LOGIN,
            LOGIN_PATH,
            MANAGER,
            "GetSessionByPID",
            &(std::process::id(),),
            Pending::SessionByPid,
        );
    }

    fn request_session_by_id(&mut self) {
        let Ok(id) = std::env::var("XDG_SESSION_ID") else { return };
        if id.is_empty() || id.len() > 256 {
            return;
        }
        request(&self.connection, &mut self.pending, LOGIN, LOGIN_PATH, MANAGER, "GetSession", &(id,), Pending::SessionById);
    }

    fn request_properties(&mut self) {
        let Some(path) = self.session_path.clone() else { return };
        request(
            &self.connection,
            &mut self.pending,
            LOGIN,
            &path,
            PROPERTIES,
            "GetAll",
            &(SESSION,),
            Pending::SessionProperties,
        );
    }

    fn request_inhibitor(&mut self) {
        self.inhibitor_wanted = true;
        if self.owner.is_empty() || self.inhibitor.is_some() || self.inhibitor_pending {
            return;
        }
        self.inhibitor_pending = request(
            &self.connection,
            &mut self.pending,
            LOGIN,
            LOGIN_PATH,
            MANAGER,
            "Inhibit",
            &("sleep", "Telegram", "Report sleep to the application", "delay"),
            Pending::Inhibitor,
        );
    }

    fn session_properties(&mut self, properties: &HashMap<String, OwnedValue>) -> Vec<(u32, u32)> {
        let mut events = Vec::new();
        if let Some(active) = properties.get("Active").and_then(boolean) {
            events.push((ACTIVE, flag(active)));
        }
        if let Some(locked) = properties.get("LockedHint").and_then(boolean) {
            self.locked = locked;
            events.push((LOCKED, flag(locked)));
        }
        events
    }
}

impl Desktop {
    fn saver_index(&self, name: &str) -> Option<usize> {
        self.savers.iter().position(|saver| saver.name == name)
    }

    fn request_saver(&mut self, index: usize) {
        let saver = &self.savers[index];
        if saver.owner.is_empty() {
            return;
        }
        let (name, path) = (saver.name, saver.path);
        request(&self.connection, &mut self.pending, name, path, name, "GetActive", &(), Pending::ScreenSaverActive(index));
    }

    fn request_display(&mut self) {
        if self.display_owner.is_empty() {
            return;
        }
        request(
            &self.connection,
            &mut self.pending,
            DISPLAY,
            DISPLAY_PATH,
            PROPERTIES,
            "Get",
            &(DISPLAY, "PowerSaveMode"),
            Pending::DisplayPower,
        );
    }

    fn update_saver(&mut self, index: usize, active: Option<bool>, lost: bool) -> Vec<(u32, u32)> {
        self.savers[index].active = active;
        let present = self.savers.iter().any(|saver| !saver.owner.is_empty());
        let combined = self.savers.iter().any(|saver| saver.active == Some(true));
        let mut events = Vec::new();
        if lost && self.saver_present && !present {
            events.push((SCREEN_SAVER_LOST, 0));
        } else if combined != self.saver_active || (present && self.savers[index].active.is_some() && active.is_some()) {
            events.push((SCREEN_SAVER, flag(combined)));
        }
        self.saver_present = present;
        self.saver_active = combined;
        events
    }
}

fn display_asleep(mode: i32) -> Option<bool> {
    match mode {
        0 => Some(false),
        1..=3 => Some(true),
        _ => None,
    }
}

fn owner_change(message: &Message) -> Option<(String, String, String)> {
    bounded(message).then(|| message.body().deserialize::<(String, String, String)>().ok()).flatten()
}

fn receive_system(message: &Message) {
    let header = message.header();
    let from = sender(message).to_owned();
    let mut events: Vec<(u32, u32, u32)> = Vec::new();
    let event = lock().as_mut().and_then(|session| {
        let event = session.event;
        let next = &mut session.next_acknowledgement;
        let saver_active = session.desktop.as_ref().is_some_and(|desktop| desktop.saver_active);
        let system = session.system.as_mut()?;
        match message.message_type() {
            kind @ (Type::MethodReturn | Type::Error) => {
                let purpose = header.reply_serial().and_then(|serial| system.pending.remove(&serial))?;
                let replied = kind == Type::MethodReturn && bounded(message);
                if kind == Type::Error && purpose == Pending::Inhibitor {
                    system.inhibitor_pending = false;
                }
                if kind == Type::Error && purpose != Pending::SessionByPid {
                    return Some(event);
                }
                match purpose {
                    Pending::SessionByPid | Pending::SessionById => {
                        let path = replied.then(|| message.body().deserialize::<OwnedObjectPath>().ok()).flatten();
                        match path {
                            Some(path) => {
                                system.session_path = Some(path.as_str().to_owned());
                                system.request_properties();
                            }
                            None if purpose == Pending::SessionByPid => system.request_session_by_id(),
                            None => {}
                        }
                    }
                    Pending::SessionProperties => {
                        if let Some(properties) = replied
                            .then(|| message.body().deserialize::<HashMap<String, OwnedValue>>().ok())
                            .flatten()
                        {
                            events.extend(system.session_properties(&properties).into_iter().map(|(kind, code)| (kind, 0, code)));
                        }
                    }
                    Pending::Inhibitor => {
                        system.inhibitor_pending = false;
                        if let Some(fd) = replied.then(|| message.body().deserialize::<OwnedFd>().ok()).flatten()
                            && system.inhibitor_wanted
                            && system.inhibitor.is_none()
                        {
                            system.inhibitor = Some(fd);
                        }
                    }
                    _ => {}
                }
            }
            Type::Signal => {
                let interface = header.interface().map(|name| name.as_str());
                let member = header.member().map(|name| name.as_str());
                let path = header.path().map(|path| path.as_str()).unwrap_or_default();
                if interface == Some("org.freedesktop.DBus") && member == Some("NameOwnerChanged") && from == "org.freedesktop.DBus" {
                    let (name, old, new) = owner_change(message)?;
                    if name == LOGIN {
                        system.owner = new.clone();
                        if !old.is_empty() {
                            system.session_path = None;
                            system.inhibitor = None;
                            system.inhibitor_pending = false;
                            system.sleeping = false;
                            system.acknowledgements.clear();
                            system.pending.clear();
                            events.push((LOGIN_LOST, 0, 0));
                        }
                        if !new.is_empty() {
                            system.request_session();
                            if !system.sleeping {
                                system.request_inhibitor();
                            }
                        }
                    }
                } else if !system.owner.is_empty() && from == system.owner && bounded(message) {
                    match (interface, member) {
                        (Some(MANAGER), Some("PrepareForSleep")) if path == LOGIN_PATH => {
                            let sleeping = message.body().deserialize::<bool>().ok()?;
                            system.sleeping = sleeping;
                            if sleeping {
                                *next = next.wrapping_add(1).max(1);
                                system.acknowledgements.insert(*next);
                                events.push((SLEEPING, *next, 1));
                            } else {
                                system.acknowledgements.clear();
                                system.request_inhibitor();
                                events.push((SLEEPING, 0, 0));
                            }
                        }
                        (Some(SESSION), Some("Lock")) if system.session_path.as_deref() == Some(path) => {
                            system.locked = true;
                            events.push((LOCKED, 0, 1));
                        }
                        (Some(SESSION), Some("Unlock")) if system.session_path.as_deref() == Some(path) => {
                            system.locked = false;
                            events.push((LOCKED, 0, 0));
                            if !saver_active {
                                events.push((SCREEN_SAVER, 0, 0));
                            }
                        }
                        (Some(PROPERTIES), Some("PropertiesChanged")) if system.session_path.as_deref() == Some(path) => {
                            let (interface, changed, invalidated) =
                                message.body().deserialize::<(String, HashMap<String, OwnedValue>, Vec<String>)>().ok()?;
                            if interface == SESSION {
                                events.extend(system.session_properties(&changed).into_iter().map(|(kind, code)| (kind, 0, code)));
                                if invalidated.iter().any(|name| name == "Active" || name == "LockedHint") {
                                    system.request_properties();
                                }
                            }
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
        Some(event)
    });
    if let Some(event) = event {
        for (kind, id, code) in events {
            emit(event, kind, id, code);
        }
    }
}

fn receive_desktop(message: &Message) {
    let header = message.header();
    let from = sender(message).to_owned();
    let mut events: Vec<(u32, u32)> = Vec::new();
    let event = lock().as_mut().and_then(|session| {
        let event = session.event;
        let desktop = session.desktop.as_mut()?;
        match message.message_type() {
            kind @ (Type::MethodReturn | Type::Error) => {
                let purpose = header.reply_serial().and_then(|serial| desktop.pending.remove(&serial))?;
                if !bounded(message) {
                    return Some(event);
                }
                match purpose {
                    Pending::ScreenSaverActive(index) if kind == Type::Error => {
                        if index == 0 && !desktop.savers[0].owner.is_empty() {
                            let name = desktop.savers[0].name;
                            request(&desktop.connection, &mut desktop.pending, name, "/ScreenSaver", name, "GetActive", &(), Pending::ScreenSaverActive(2));
                        }
                    }
                    Pending::ScreenSaverActive(index) => {
                        let saver = index.min(1);
                        if let Ok(active) = message.body().deserialize::<bool>()
                            && !desktop.savers[saver].owner.is_empty()
                        {
                            events.extend(desktop.update_saver(saver, Some(active), false));
                        }
                    }
                    Pending::DisplayPower => {
                        if let Ok(value) = message.body().deserialize::<OwnedValue>()
                            && let Ok(mode) = i32::try_from(&value)
                            && let Some(asleep) = display_asleep(mode)
                        {
                            events.push((DISPLAYS_ASLEEP, flag(asleep)));
                        }
                    }
                    _ => {}
                }
            }
            Type::Signal => {
                let interface = header.interface().map(|name| name.as_str());
                let member = header.member().map(|name| name.as_str());
                let path = header.path().map(|path| path.as_str()).unwrap_or_default();
                if interface == Some("org.freedesktop.DBus") && member == Some("NameOwnerChanged") && from == "org.freedesktop.DBus" {
                    let (name, old, new) = owner_change(message)?;
                    if let Some(index) = desktop.saver_index(&name) {
                        desktop.savers[index].owner = new.clone();
                        if !old.is_empty() {
                            events.extend(desktop.update_saver(index, None, true));
                        }
                        if !new.is_empty() {
                            desktop.request_saver(index);
                        }
                    } else if name == DISPLAY {
                        desktop.display_owner = new.clone();
                        if !old.is_empty() {
                            events.push((DISPLAY_LOST, 0));
                        }
                        if !new.is_empty() {
                            desktop.request_display();
                        }
                    }
                } else if bounded(message) {
                    if member == Some("ActiveChanged")
                        && let Some(index) = interface.and_then(|interface| desktop.saver_index(interface))
                        && !desktop.savers[index].owner.is_empty()
                        && from == desktop.savers[index].owner
                        && (path == desktop.savers[index].path || (index == 0 && path == "/ScreenSaver"))
                        && let Ok(active) = message.body().deserialize::<bool>()
                    {
                        events.extend(desktop.update_saver(index, Some(active), false));
                    } else if interface == Some(PROPERTIES)
                        && member == Some("PropertiesChanged")
                        && path == DISPLAY_PATH
                        && !desktop.display_owner.is_empty()
                        && from == desktop.display_owner
                        && let Ok((interface, changed, invalidated)) =
                            message.body().deserialize::<(String, HashMap<String, OwnedValue>, Vec<String>)>()
                        && interface == DISPLAY
                    {
                        if let Some(mode) = changed.get("PowerSaveMode").and_then(|value| i32::try_from(value).ok()) {
                            if let Some(asleep) = display_asleep(mode) {
                                events.push((DISPLAYS_ASLEEP, flag(asleep)));
                            }
                        } else if invalidated.iter().any(|name| name == "PowerSaveMode") {
                            desktop.request_display();
                        }
                    }
                }
            }
            _ => {}
        }
        Some(event)
    });
    if let Some(event) = event {
        for (kind, code) in events {
            emit(event, kind, 0, code);
        }
    }
}

fn owner(bus: &DBusProxy<'_>, name: &str) -> String {
    name.try_into()
        .ok()
        .and_then(|name| bus.get_name_owner(name).ok())
        .map(|name| name.to_string())
        .unwrap_or_default()
}

fn connect_system(connection: Connection) -> zbus::Result<System> {
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{LOGIN}',path='{LOGIN_PATH}',interface='{MANAGER}',member='PrepareForSleep'"),
        format!("type='signal',sender='{LOGIN}',interface='{SESSION}'"),
        format!("type='signal',sender='{LOGIN}',interface='{PROPERTIES}',member='PropertiesChanged'"),
        format!("type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{LOGIN}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    Ok(System {
        owner: owner(&bus, LOGIN),
        connection,
        pending: HashMap::new(),
        session_path: None,
        inhibitor: None,
        inhibitor_wanted: true,
        inhibitor_pending: false,
        sleeping: false,
        acknowledgements: HashSet::new(),
        locked: false,
    })
}

fn connect_desktop(connection: Connection) -> zbus::Result<Desktop> {
    let bus = DBusProxy::new(&connection)?;
    let mut rules = vec![
        format!("type='signal',sender='{DISPLAY}',path='{DISPLAY_PATH}',interface='{PROPERTIES}',member='PropertiesChanged'"),
        format!("type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{DISPLAY}'"),
    ];
    for name in [FREEDESKTOP_SAVER, GNOME_SAVER] {
        rules.push(format!("type='signal',sender='{name}',interface='{name}',member='ActiveChanged'"));
        rules.push(format!(
            "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{name}'"
        ));
    }
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    Ok(Desktop {
        savers: [
            Saver { name: FREEDESKTOP_SAVER, path: "/org/freedesktop/ScreenSaver", owner: owner(&bus, FREEDESKTOP_SAVER), active: None },
            Saver { name: GNOME_SAVER, path: "/org/gnome/ScreenSaver", owner: owner(&bus, GNOME_SAVER), active: None },
        ],
        display_owner: owner(&bus, DISPLAY),
        connection,
        pending: HashMap::new(),
        saver_active: false,
        saver_present: false,
    })
}

fn watch(connection: Connection, system: bool, event: Event) -> std::io::Result<()> {
    let name = if system { "loom-session-system" } else { "loom-session-desktop" };
    thread::Builder::new().name(name.into()).spawn(move || {
        for message in MessageIterator::from(&connection) {
            match message {
                Ok(message) if system => receive_system(&message),
                Ok(message) => receive_desktop(&message),
                Err(_) => break,
            }
        }
        let events = lock().as_mut().map(|session| {
            if system {
                if let Some(system) = session.system.as_mut() {
                    let lost = !system.owner.is_empty();
                    system.owner.clear();
                    system.inhibitor = None;
                    system.acknowledgements.clear();
                    return if lost { vec![LOGIN_LOST] } else { Vec::new() };
                }
                Vec::new()
            } else if let Some(desktop) = session.desktop.as_mut() {
                let mut events = Vec::new();
                if desktop.savers.iter().any(|saver| !saver.owner.is_empty()) {
                    events.push(SCREEN_SAVER_LOST);
                }
                if !desktop.display_owner.is_empty() {
                    events.push(DISPLAY_LOST);
                }
                for saver in &mut desktop.savers {
                    saver.owner.clear();
                    saver.active = None;
                }
                desktop.display_owner.clear();
                desktop.saver_active = false;
                desktop.saver_present = false;
                events
            } else {
                Vec::new()
            }
        });
        for kind in events.into_iter().flatten() {
            emit(event, kind, 0, 0);
        }
    })?;
    Ok(())
}

#[ffi_export]
pub fn loom_session_connect(event: extern "C" fn(u32, u32, u32, char_p::Raw)) -> bool {
    let mut state = lock();
    if state.is_some() {
        return state.as_ref().is_some_and(|session| session.system.is_some() || session.desktop.is_some());
    }
    let timeout = std::time::Duration::from_secs(3);
    let system = Builder::system()
        .and_then(|builder| builder.method_timeout(timeout).build())
        .and_then(connect_system)
        .ok();
    let desktop = Builder::session()
        .and_then(|builder| builder.method_timeout(timeout).build())
        .and_then(connect_desktop)
        .ok();
    if system.is_none() && desktop.is_none() {
        return false;
    }
    let system_connection = system.as_ref().map(|system| system.connection.clone());
    let desktop_connection = desktop.as_ref().map(|desktop| desktop.connection.clone());
    *state = Some(Session { event, system, desktop, next_acknowledgement: 0 });
    if let Some(session) = state.as_mut() {
        if let Some(system) = session.system.as_mut() {
            system.request_session();
            system.request_inhibitor();
        }
        if let Some(desktop) = session.desktop.as_mut() {
            desktop.saver_present = desktop.savers.iter().any(|saver| !saver.owner.is_empty());
            for index in 0..desktop.savers.len() {
                desktop.request_saver(index);
            }
            desktop.request_display();
        }
    }
    drop(state);
    let mut watching = false;
    if let Some(connection) = system_connection {
        watching |= watch(connection, true, event).is_ok();
    }
    if let Some(connection) = desktop_connection {
        watching |= watch(connection, false, event).is_ok();
    }
    watching
}

#[ffi_export]
pub fn loom_session_handled(id: u32) {
    lock().as_mut().and_then(|session| session.system.as_mut()).map(|system| {
        if system.acknowledgements.remove(&id) && system.acknowledgements.is_empty() && system.sleeping {
            system.inhibitor_wanted = false;
            system.inhibitor = None;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn display_power_modes_map_to_sleep() {
        assert_eq!(display_asleep(0), Some(false));
        assert_eq!(display_asleep(1), Some(true));
        assert_eq!(display_asleep(2), Some(true));
        assert_eq!(display_asleep(3), Some(true));
        assert_eq!(display_asleep(-1), None);
        assert_eq!(display_asleep(4), None);
    }

    fn desktop() -> Desktop {
        Desktop {
            connection: Connection::session().unwrap(),
            pending: HashMap::new(),
            savers: [
                Saver { name: FREEDESKTOP_SAVER, path: "/org/freedesktop/ScreenSaver", owner: ":1.1".into(), active: None },
                Saver { name: GNOME_SAVER, path: "/org/gnome/ScreenSaver", owner: String::new(), active: None },
            ],
            saver_active: false,
            saver_present: true,
            display_owner: String::new(),
        }
    }

    #[test]
    fn screen_saver_loss_is_reported_when_the_last_service_leaves() {
        let Ok(connection) = Connection::session() else { return };
        let mut desktop = desktop();
        desktop.connection = connection;
        assert_eq!(desktop.update_saver(0, Some(true), false), vec![(SCREEN_SAVER, 1)]);
        assert_eq!(desktop.update_saver(0, Some(true), false), vec![(SCREEN_SAVER, 1)]);
        desktop.savers[0].owner.clear();
        assert_eq!(desktop.update_saver(0, None, true), vec![(SCREEN_SAVER_LOST, 0)]);
    }

    #[test]
    fn session_properties_report_activity_and_lock() {
        let Ok(connection) = Connection::system() else { return };
        let mut system = System {
            connection,
            pending: HashMap::new(),
            owner: ":1.2".into(),
            session_path: None,
            inhibitor: None,
            inhibitor_wanted: false,
            inhibitor_pending: false,
            sleeping: false,
            acknowledgements: HashSet::new(),
            locked: false,
        };
        let properties = HashMap::from([
            ("Active".to_string(), OwnedValue::from(true)),
            ("LockedHint".to_string(), OwnedValue::from(true)),
            ("State".to_string(), OwnedValue::try_from(Value::from("active")).unwrap()),
        ]);
        let mut events = system.session_properties(&properties);
        events.sort();
        assert_eq!(events, vec![(ACTIVE, 1), (LOCKED, 1)]);
        assert!(system.locked);
    }
}
