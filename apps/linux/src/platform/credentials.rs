use serde_json::{Value, json};

fn entry() -> Result<keyring::Entry, keyring::Error> {
    keyring::Entry::new(crate::APP_ID, "session")
}

pub fn restore() -> Option<Value> {
    let text = entry().ok()?.get_password().ok()?;
    if text.len() > 64 * 1024 {
        return None;
    }
    serde_json::from_str(&text).ok()
}

pub fn save(user: &Value) -> bool {
    user.get("token")
        .and_then(Value::as_str)
        .filter(|t| !t.is_empty())
        .is_some()
        && entry()
            .and_then(|entry| entry.set_password(&json!({"token":user["token"],"username":user["username"],"id":user["id"],"avatar":user["avatar"]}).to_string()))
            .is_ok()
}

pub fn clear() -> bool {
    matches!(
        entry().and_then(|entry| entry.delete_credential()),
        Ok(()) | Err(keyring::Error::NoEntry)
    )
}
