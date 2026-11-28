use forgejo_api::{Auth, Forgejo};
use std::{
    collections::{BTreeMap, BTreeSet},
    io::ErrorKind,
    path::Path,
};
use tokio::io::AsyncWriteExt;
use url::Url;

use crate::{ftl_eprintln, ftl_eyre};

#[derive(serde::Serialize, serde::Deserialize, Clone, Default)]
pub struct KeyInfo {
    pub hosts: BTreeMap<String, LoginInfo>,
    #[serde(default)]
    pub aliases: BTreeMap<String, String>,
    #[serde(default)]
    pub default_ssh: BTreeSet<String>,
}

impl KeyInfo {
    // Try the old path for backwards compatibility
    // Give this a release or two for users to migrate and then remove this codepath
    async fn load_fallback(new_path: &Path) -> eyre::Result<Self> {
        let fallback = directories::ProjectDirs::from("", "Cyborus", "forgejo-cli")
            .ok_or_else(|| ftl_eyre!("msg-project-dir-not-found"))?
            .data_dir()
            .join("keys.json");
        let json = tokio::fs::read(fallback).await;
        let this = match json {
            Ok(x) => {
                ftl_eprintln!("msg-old-key-file-read");
                serde_json::from_slice::<Self>(strip_bom(&x))?
            }
            Err(e) if e.kind() == ErrorKind::NotFound => {
                return Ok(Self::default());
            }
            Err(e) => return Err(e.into()),
        };
        if this.save().await.is_err() {
            ftl_eprintln!(
                "msg-save-migrated-key-file-fail",
                path = new_path.to_string_lossy()
            );
        }
        Ok(this)
    }

    pub async fn load() -> eyre::Result<Self> {
        let path = directories::ProjectDirs::from("", "forgejo-cli", "forgejo-cli")
            .ok_or_else(|| ftl_eyre!("msg-project-dir-not-found"))?
            .data_dir()
            .join("keys.json");
        let json = tokio::fs::read(path.as_path()).await;
        let this = match json {
            Ok(x) => serde_json::from_slice::<Self>(strip_bom(&x))?,
            Err(e) if e.kind() == ErrorKind::NotFound => {
                KeyInfo::load_fallback(path.as_path()).await?
            }
            Err(e) => return Err(e.into()),
        };
        Ok(this)
    }

    pub async fn save(&self) -> eyre::Result<()> {
        let json = serde_json::to_vec_pretty(self)?;
        let dirs = directories::ProjectDirs::from("", "forgejo-cli", "forgejo-cli")
            .ok_or_else(|| ftl_eyre!("msg-project-dir-not-found"))?;
        let dir = dirs.data_dir();

        tokio::fs::create_dir_all(dir).await?;

        // Write to a temp file in the same directory, then rename over the
        // original. `std::fs::rename` maps to MoveFileExW(MOVEFILE_REPLACE_EXISTING)
        // on Windows, so concurrent readers either see the old or the new file,
        // never a truncated one.
        let final_path = dir.join("keys.json");
        let tmp_path = dir.join(format!(
            ".keys.json.tmp.{}.{:016x}",
            std::process::id(),
            rand::random::<u64>()
        ));

        let mut options = std::fs::OpenOptions::new();
        options.create_new(true).write(true);

        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }

        let write_result = async {
            let mut file = tokio::fs::OpenOptions::from(options)
                .open(&tmp_path)
                .await?;
            file.write_all(&json).await?;
            file.sync_all().await?;
            drop(file);
            tokio::fs::rename(&tmp_path, &final_path).await?;
            Ok::<(), std::io::Error>(())
        }
        .await;

        if let Err(err) = write_result {
            let _ = tokio::fs::remove_file(&tmp_path).await;
            return Err(err.into());
        }

        Ok(())
    }

    /// Find the stored key that a `host[:port][/subpath]` value refers to.
    ///
    /// Keys in `keys.json` are produced by `crate::host_name()` and may carry a
    /// trailing slash. Prefer an exact match after normalizing, then the
    /// longest key that matches on a path boundary.
    pub fn lookup_login_key(&self, needle: &str) -> Option<&str> {
        let needle = normalize_host_key(needle);

        if let Some((key, _)) = self
            .hosts
            .iter()
            .find(|(key, _)| normalize_host_key(key) == needle)
        {
            return Some(key.as_str());
        }

        self.hosts
            .keys()
            .filter(|key| {
                let key = normalize_host_key(key);
                needle.len() > key.len()
                    && needle.starts_with(key)
                    && needle.as_bytes().get(key.len()) == Some(&b'/')
            })
            .max_by_key(|key| key.len())
            .map(|key| key.as_str())
    }

    pub fn get_login(&mut self, url: &Url) -> Option<&mut LoginInfo> {
        let key = self.lookup_login_key(crate::host_name(url))?.to_owned();
        self.hosts.get_mut(&key)
    }

    pub async fn get_api(&mut self, url: &Url) -> eyre::Result<Forgejo> {
        match self.get_login(url) {
            Some(login) => {
                let was_refreshed = login.refresh(url).await?;
                let api = login.api_for(url).await?;
                if was_refreshed {
                    self.save().await?;
                }
                Ok(api)
            }
            None => Forgejo::with_user_agent(Auth::None, url.clone(), crate::USER_AGENT)
                .map_err(Into::into),
        }
    }

    pub fn deref_alias(&self, url: url::Url) -> url::Url {
        let host = normalize_host_key(crate::host_name(&url));
        let replacement = self
            .aliases
            .iter()
            .find(|(key, _)| normalize_host_key(key) == host)
            .map(|(_, replacement)| replacement);

        match replacement {
            Some(replacement) => {
                let s = format!(
                    "{}{}{}",
                    &url[..url::Position::BeforeHost],
                    replacement,
                    &url[url::Position::AfterPort..]
                );
                url::Url::parse(&s).unwrap()
            }
            None => url,
        }
    }
}

#[derive(serde::Serialize, serde::Deserialize, Clone)]
#[serde(tag = "type")]
pub enum LoginInfo {
    Application {
        token: String,
    },
    OAuth {
        token: String,
        refresh_token: String,
        expires_at: time::OffsetDateTime,
    },
}

/// Strip a trailing `/` so keys produced from `https://host` and
/// `https://host/` compare equal.
pub fn normalize_host_key(key: &str) -> &str {
    key.trim_end_matches('/')
}

/// Windows editors and PowerShell 5.1's `-Encoding utf8` prepend a UTF-8 BOM,
/// which `serde_json` rejects. Accept both forms.
fn strip_bom(bytes: &[u8]) -> &[u8] {
    bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes)
}

impl LoginInfo {
    pub fn token(&self) -> &str {
        match self {
            LoginInfo::Application { token } | LoginInfo::OAuth { token, .. } => token,
        }
    }

    pub fn expires_at(&self) -> Option<time::OffsetDateTime> {
        match self {
            LoginInfo::OAuth { expires_at, .. } => Some(*expires_at),
            LoginInfo::Application { .. } => None,
        }
    }

    pub(crate) async fn refresh(&mut self, url: &Url) -> eyre::Result<bool> {
        if let LoginInfo::OAuth {
            token,
            refresh_token,
            expires_at,
            ..
        } = self
            && time::OffsetDateTime::now_utc() >= *expires_at
        {
            let api = Forgejo::with_user_agent(Auth::None, url.clone(), crate::USER_AGENT)?;
            let client_id = crate::auth::get_client_info_for(url)
                .await?
                .ok_or_else(|| eyre::eyre!("Can't refresh token: no client info for {url}."))?;
            let response = api
                .oauth_get_access_token(forgejo_api::structs::OAuthTokenRequest::Refresh {
                    refresh_token,
                    client_id: &client_id,
                    client_secret: "",
                })
                .await?;
            *token = response.access_token;
            *refresh_token = response.refresh_token;
            // A minute less, in case any weirdness happens at the exact moment it
            // expires. Better to refresh slightly too soon than slightly too late.
            let expires_in =
                std::time::Duration::from_secs(response.expires_in.saturating_sub(60) as u64);
            *expires_at = time::OffsetDateTime::now_utc() + expires_in;
            return Ok(true);
        }
        Ok(false)
    }

    pub async fn api_for(&self, url: &Url) -> eyre::Result<Forgejo> {
        match self {
            LoginInfo::Application { token, .. } => {
                let api =
                    Forgejo::with_user_agent(Auth::Token(token), url.clone(), crate::USER_AGENT)?;
                Ok(api)
            }
            LoginInfo::OAuth { token, .. } => {
                let api =
                    Forgejo::with_user_agent(Auth::Token(token), url.clone(), crate::USER_AGENT)?;
                Ok(api)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn login(token: &str) -> LoginInfo {
        LoginInfo::Application {
            token: token.to_owned(),
        }
    }

    #[test]
    fn exact_match_ignores_trailing_slash() {
        let mut keys = KeyInfo::default();
        keys.hosts.insert("git.example.com/".into(), login("a"));

        assert_eq!(
            keys.lookup_login_key("git.example.com"),
            Some("git.example.com/")
        );
        assert_eq!(
            keys.lookup_login_key("git.example.com/"),
            Some("git.example.com/")
        );
    }

    #[test]
    fn subpath_matches_only_on_a_path_boundary() {
        let mut keys = KeyInfo::default();
        keys.hosts
            .insert("git.example.com:3000/forgejo/".into(), login("a"));

        assert_eq!(
            keys.lookup_login_key("git.example.com:3000/forgejo/owner/repo"),
            Some("git.example.com:3000/forgejo/")
        );
        assert_eq!(
            keys.lookup_login_key("git.example.com:3000/forgejo2/owner/repo"),
            None
        );
    }

    #[test]
    fn longest_prefix_wins() {
        let mut keys = KeyInfo::default();
        keys.hosts.insert("git.example.com/".into(), login("a"));
        keys.hosts
            .insert("git.example.com/team/".into(), login("b"));

        assert_eq!(
            keys.lookup_login_key("git.example.com/team/repo"),
            Some("git.example.com/team/")
        );
        assert_eq!(
            keys.lookup_login_key("git.example.com/other/repo"),
            Some("git.example.com/")
        );
    }

    #[test]
    fn unrelated_host_does_not_match() {
        let mut keys = KeyInfo::default();
        keys.hosts.insert("git.example.com/".into(), login("a"));

        assert_eq!(keys.lookup_login_key("evil.example.com/repo"), None);
    }

    #[test]
    fn bom_is_stripped() {
        let bytes = b"\xEF\xBB\xBF{\"hosts\":{}}";
        assert_eq!(strip_bom(bytes), b"{\"hosts\":{}}");
        assert_eq!(strip_bom(b"{}"), b"{}");
    }
}
