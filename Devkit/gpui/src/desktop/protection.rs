use safer_ffi::prelude::*;
use std::{cell::RefCell, thread};
use windows::{
    Security::Cryptography::{CryptographicBuffer, DataProtection::DataProtectionProvider},
    Storage::Streams::IBuffer,
    core::{Array, HSTRING, Result},
};

const LENGTH: usize = size_of::<u64>();

thread_local! {
    static RESULT: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

fn buffer(bytes: &[u8]) -> Result<IBuffer> {
    CryptographicBuffer::CreateFromByteArray(bytes)
}

fn bytes(buffer: &IBuffer) -> Result<Vec<u8>> {
    let mut bytes = Array::new();
    CryptographicBuffer::CopyToByteArray(buffer, &mut bytes)?;
    Ok(bytes.to_vec())
}

fn bound(data: &[u8], entropy: &[u8]) -> Vec<u8> {
    [&(entropy.len() as u64).to_le_bytes(), entropy, data].concat()
}

fn unbound(plain: &[u8], entropy: &[u8]) -> Option<Vec<u8>> {
    let (length, rest) = plain.split_at_checked(LENGTH)?;
    if length != (entropy.len() as u64).to_le_bytes() {
        return None;
    }
    rest.strip_prefix(entropy).map(<[u8]>::to_vec)
}

fn protect(data: &[u8], entropy: &[u8]) -> Option<Vec<u8>> {
    let sealed = || {
        let provider = DataProtectionProvider::CreateOverloadExplicit(&HSTRING::from("LOCAL=user"))?;
        bytes(&provider.ProtectAsync(&buffer(&bound(data, entropy))?)?.join()?)
    };
    sealed().ok()
}

fn unprotect(data: &[u8], entropy: &[u8]) -> Option<Vec<u8>> {
    let opened = || bytes(&DataProtectionProvider::new()?.UnprotectAsync(&buffer(data)?)?.join()?);
    unbound(&opened().ok()?, entropy)
}

#[ffi_export]
pub fn loom_protection_run(opens: bool, data: c_slice::Ref<'_, u8>, entropy: c_slice::Ref<'_, u8>) -> i64 {
    let (data, entropy) = (data.as_slice(), entropy.as_slice());
    let work = if opens { unprotect } else { protect };
    let result = thread::scope(|scope| scope.spawn(|| work(data, entropy)).join().ok().flatten());
    let size = result.as_ref().map_or(-1, |bytes| bytes.len() as i64);
    RESULT.set(result.unwrap_or_default());
    size
}

#[ffi_export]
pub fn loom_protection_take(mut bytes: c_slice::Mut<'_, u8>) -> bool {
    let result = RESULT.take();
    let fits = result.len() == bytes.len();
    if fits {
        bytes.copy_from_slice(&result);
    }
    fits
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(opens: bool, data: &[u8], entropy: &[u8]) -> Option<Vec<u8>> {
        let size = usize::try_from(loom_protection_run(opens, data.into(), entropy.into())).ok()?;
        let mut bytes = vec![0; size];
        loom_protection_take(bytes.as_mut_slice().into()).then_some(bytes)
    }

    #[test]
    fn a_secret_opens_only_with_its_own_entropy() {
        for secret in [&b""[..], b"secret", &vec![7; 1 << 20]] {
            let sealed = run(false, secret, b"1:sa").unwrap();
            assert_eq!(run(true, &sealed, b"1:sa").as_deref(), Some(secret));
            for other in [&b""[..], b"1:s", b"1:sab", b"1:sb"] {
                assert_eq!(run(true, &sealed, other), None);
            }
        }
    }

    #[test]
    fn a_sealed_secret_is_unreadable_and_differs_each_time() {
        let secret = b"correct horse battery staple";
        let (first, second) = (run(false, secret, b"e").unwrap(), run(false, secret, b"e").unwrap());
        assert_ne!(first, second);
        assert!(!first.windows(secret.len()).any(|part| part == secret));
    }

    #[test]
    fn damaged_data_does_not_open() {
        let mut sealed = run(false, b"secret", b"e").unwrap();
        assert_eq!(run(true, &sealed[..sealed.len() - 1], b"e"), None);
        *sealed.last_mut().unwrap() ^= 1;
        assert_eq!(run(true, &sealed, b"e"), None);
        assert_eq!(run(true, b"", b"e"), None);
        assert_eq!(run(true, b"not sealed", b"e"), None);
    }

    #[test]
    fn a_result_is_given_out_once_and_only_whole() {
        assert!(loom_protection_run(false, b"secret"[..].into(), b"e"[..].into()) > 1);
        assert!(!loom_protection_take([0; 1].as_mut_slice().into()));
        assert!(loom_protection_take([].as_mut_slice().into()));
    }

    #[test]
    fn a_short_or_foreign_plain_text_has_no_secret() {
        assert_eq!(unbound(&[0; 7], b""), None);
        assert_eq!(unbound(&bound(b"data", b"ab"), b"a"), None);
        assert_eq!(unbound(&bound(b"bdata", b"a"), b"ab"), None);
        assert_eq!(unbound(&bound(b"data", b"ab"), b"ab").as_deref(), Some(&b"data"[..]));
    }
}
