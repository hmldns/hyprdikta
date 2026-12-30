//! A short-lived keyboard. The parent watches focus and may interrupt us.
//! Never flush a key press on its own. Disable repeat in the keymap as well.
use std::{
    fs::File,
    io::{self, Read, Write},
    os::fd::{AsFd, FromRawFd},
    process::ExitCode,
};
use wayland_client::{
    Connection, Dispatch, QueueHandle, delegate_noop,
    globals::{GlobalListContents, registry_queue_init},
    protocol::{wl_registry, wl_seat::WlSeat},
};
use wayland_protocols_misc::zwp_virtual_keyboard_v1::client::{
    zwp_virtual_keyboard_manager_v1::ZwpVirtualKeyboardManagerV1 as Manager,
    zwp_virtual_keyboard_v1::ZwpVirtualKeyboardV1 as Keyboard,
};

#[path = "../focus.rs"]
mod focus;

struct Client;
delegate_noop!(Client: ignore WlSeat);
delegate_noop!(Client: Manager);
delegate_noop!(Client: Keyboard);
impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for Client {
    fn event(
        _: &mut Self,
        _: &wl_registry::WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

fn keymap(keys: &[char]) -> io::Result<(File, u32)> {
    // Anonymous RAM-backed keymap. Only numeric Unicode scalars enter XKB.
    let fd = unsafe { libc::memfd_create(c"hyprdikta".as_ptr(), libc::MFD_CLOEXEC) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    // memfd_create returned a fresh owned descriptor.
    let mut file = unsafe { File::from_raw_fd(fd) };
    let mut data = String::from("xkb_keymap { xkb_keycodes { minimum=8; maximum=255;");
    for i in 0..keys.len() {
        data.push_str(&format!("<K{i}>={};", i + 10));
    }
    data.push_str("}; xkb_types { include \"complete\" }; xkb_compatibility {}; xkb_symbols {");
    for (i, ch) in keys.iter().enumerate() {
        let sym = match ch {
            '\r' => "Return".into(),
            _ => format!("U{:04X}", *ch as u32),
        };
        data.push_str(&format!("key <K{i}> {{ repeat=no, [ {sym} ] }};"));
    }
    data.push_str("}; };\0");
    file.write_all(data.as_bytes())?;
    Ok((file, data.len() as u32))
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let mut text = String::new();
    match std::env::args().nth(1).as_deref() {
        Some("--enter") => text.push('\r'),
        Some("-") => {
            io::stdin().read_to_string(&mut text)?;
            if text.is_empty()
                || text
                    .chars()
                    .any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}'))
            {
                return Err("invalid input".into());
            }
        }
        _ => return Err("expected - or --enter".into()),
    }
    // The parent covers session binding and startup. Check locally between
    // pairs as well, even if the parent is descheduled during a long write.
    let mut guard = focus::FocusGuard::watch(&std::env::var("HYPRDIKTA_DESTINATION")?)
        .ok_or("focus unavailable")?;
    let connection = Connection::connect_to_env()?;
    let (globals, queue) = registry_queue_init::<Client>(&connection)?;
    let handle = queue.handle();
    let seat: WlSeat = globals.bind(&handle, 1..=1, ())?;
    let manager: Manager = globals.bind(&handle, 1..=1, ())?;
    let keyboard = manager.create_virtual_keyboard(&seat, &handle, ());
    let mut input = text.chars().peekable();
    let mut started = false;
    while input.peek().is_some() {
        let mut keys = Vec::new();
        let mut codes = Vec::new();
        while let Some(&ch) = input.peek() {
            let index = match keys.iter().position(|&key| key == ch) {
                Some(i) => i,
                None if keys.len() == 200 => break,
                None => {
                    keys.push(ch);
                    keys.len() - 1
                }
            };
            codes.push(index as u32 + 2);
            input.next();
        }
        let (file, size) = keymap(&keys)?;
        keyboard.keymap(1, file.as_fd(), size);
        connection.roundtrip()?;
        for code in codes {
            // The focus socket is independent of Wayland. Allow pending
            // changes to reach the compositor, then synchronize before
            // checking focus. A change after this check is still possible.
            if started {
                std::thread::sleep(std::time::Duration::from_millis(1));
                connection.roundtrip()?;
            }
            if !guard.unchanged() {
                return Err("focus changed".into());
            }
            if !started {
                // No keys can leave before the parent has a one-byte receipt.
                // If focus interrupts setup the whole batch is still pending.
                io::stdout().write_all(b"1")?;
                io::stdout().flush()?;
                started = true;
            }
            keyboard.key(0, code, 1);
            keyboard.key(0, code, 0);
            connection.roundtrip()?;
        }
    }
    keyboard.destroy();
    connection.roundtrip()?;
    Ok(())
}

fn main() -> ExitCode {
    if run().is_ok() {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}
