use super::*;

const ALICE: &str = "0190a1b2-0000-7000-8000-00000000000a";
const BOB: &str = "0190a1b2-0000-7000-8000-00000000000b";
const CAROL: &str = "0190a1b2-0000-7000-8000-00000000000c";
const MALLORY: &str = "0190a1b2-0000-7000-8000-00000000000d";

fn peer(c: &MlsClient) -> PeerKeyPackage {
    PeerKeyPackage { profile_id: c.profile_id(), identity_key: c.identity_key(), key_package: c.key_package().unwrap() }
}

fn ids(v: &[&str]) -> Vec<String> {
    v.iter().map(|s| s.to_string()).collect()
}

/// Alice starts a group with Bob; Bob joins from the Welcome.
fn pair() -> (Arc<MlsClient>, Arc<MlsClient>, Vec<u8>) {
    let alice = MlsClient::new(ALICE.into()).unwrap();
    let bob = MlsClient::new(BOB.into()).unwrap();
    let start = alice.create_group(vec![peer(&bob)]).unwrap();
    assert_eq!(alice.confirm(start.group_id.clone()).unwrap(), start.epoch);
    let gid = bob.join(start.welcome, ids(&[ALICE, BOB])).unwrap();
    assert_eq!(gid, start.group_id);
    (alice, bob, gid)
}

#[test]
fn two_members_exchange_messages() {
    let (alice, bob, gid) = pair();
    assert_eq!(alice.epoch(gid.clone()).unwrap(), bob.epoch(gid.clone()).unwrap());

    let ct = alice.encrypt(gid.clone(), b"hi bob".to_vec()).unwrap();
    assert!(!ct.windows(6).any(|w| w == b"hi bob"), "ciphertext must not carry the text");
    let got = bob.decrypt(gid.clone(), ct.clone()).unwrap();
    assert_eq!(got.plaintext, b"hi bob");
    assert_eq!(got.sender_profile_id, ALICE);
    assert_eq!(got.sender_identity_key, alice.identity_key());

    let reply = bob.encrypt(gid.clone(), "नमस्ते alice".as_bytes().to_vec()).unwrap();
    assert_eq!(alice.decrypt(gid.clone(), reply).unwrap().plaintext, "नमस्ते alice".as_bytes());

    // The sender can't decrypt its own message (the app keeps its own copy), and nobody can decrypt one twice.
    assert!(matches!(alice.decrypt(gid.clone(), ct.clone()), Err(CryptoError::OwnMessage)));
    assert!(bob.decrypt(gid.clone(), ct).is_err());

    // Both derive the same exporter secret (later: call keys).
    let a = alice.export_secret(gid.clone(), "bucks call".into(), b"room-1".to_vec(), 32).unwrap();
    let b = bob.export_secret(gid.clone(), "bucks call".into(), b"room-1".to_vec(), 32).unwrap();
    assert_eq!(a, b);
    assert_ne!(a, alice.export_secret(gid, "bucks call".into(), b"room-2".to_vec(), 32).unwrap());
}

#[test]
fn a_member_is_added_and_removed() {
    let (alice, bob, gid) = pair();
    let carol = MlsClient::new(CAROL.into()).unwrap();
    let all = ids(&[ALICE, BOB, CAROL]);

    let before = alice.epoch(gid.clone()).unwrap();
    let c = alice.commit_changes(gid.clone(), vec![peer(&carol)], vec![]).unwrap();
    assert_eq!(c.from_epoch, before);
    // Until the server takes the commit, Alice can't send (the message would be in the wrong epoch).
    assert!(alice.encrypt(gid.clone(), b"x".to_vec()).is_err());
    alice.confirm(gid.clone()).unwrap();
    assert_eq!(bob.process_commit(gid.clone(), c.commit.clone(), all.clone()).unwrap(), HandshakeOutcome::Applied);
    // Alice sees her own commit come back from the log: already applied.
    assert_eq!(alice.process_commit(gid.clone(), c.commit, all.clone()).unwrap(), HandshakeOutcome::AlreadyApplied);
    assert_eq!(carol.join(c.welcome.unwrap(), all.clone()).unwrap(), gid);
    assert_eq!(alice.members(gid.clone()).unwrap().len(), 3);

    let ct = bob.encrypt(gid.clone(), b"welcome carol".to_vec()).unwrap();
    assert_eq!(alice.decrypt(gid.clone(), ct.clone()).unwrap().plaintext, b"welcome carol");
    assert_eq!(carol.decrypt(gid.clone(), ct).unwrap().plaintext, b"welcome carol");

    // Carol can't read what was said before she joined.
    let (a2, b2, g2) = pair();
    let old = a2.encrypt(g2.clone(), b"before".to_vec()).unwrap();
    let dave = MlsClient::new(CAROL.into()).unwrap();
    let c2 = a2.commit_changes(g2.clone(), vec![peer(&dave)], vec![]).unwrap();
    a2.confirm(g2.clone()).unwrap();
    b2.process_commit(g2.clone(), c2.commit, all.clone()).unwrap();
    dave.join(c2.welcome.unwrap(), all.clone()).unwrap();
    assert!(dave.decrypt(g2, old).is_err());

    // Removing Carol: she can't read what comes after.
    let r = alice.commit_changes(gid.clone(), vec![], vec![carol.identity_key()]).unwrap();
    assert!(r.welcome.is_none());
    alice.confirm(gid.clone()).unwrap();
    bob.process_commit(gid.clone(), r.commit.clone(), all.clone()).unwrap();
    carol.process_commit(gid.clone(), r.commit, all.clone()).unwrap();
    assert!(!carol.has_group(gid.clone()), "a removed device forgets the group");
    let after = alice.encrypt(gid.clone(), b"just us".to_vec()).unwrap();
    assert!(carol.decrypt(gid.clone(), after.clone()).is_err());
    assert_eq!(bob.decrypt(gid, after).unwrap().plaintext, b"just us");
}

#[test]
fn a_wrong_key_fails() {
    let (alice, _bob, gid) = pair();
    let ct = alice.encrypt(gid.clone(), b"secret".to_vec()).unwrap();

    // Another device of Bob's profile, not in the group: it has no state for the group.
    let bob2 = MlsClient::new(BOB.into()).unwrap();
    assert!(matches!(bob2.decrypt(gid.clone(), ct.clone()), Err(CryptoError::NoGroup)));

    // Mallory's own group that happens to have the same members: different keys, nothing decrypts.
    let (m_alice, m_bob, m_gid) = pair();
    let _ = (m_alice, m_gid);
    assert!(m_bob.decrypt(gid.clone(), ct.clone()).is_err());

    // A flipped bit in the ciphertext is refused.
    let (a3, b3, g3) = pair();
    let mut bad = a3.encrypt(g3.clone(), b"secret".to_vec()).unwrap();
    let n = bad.len();
    bad[n - 5] ^= 0x01;
    assert!(b3.decrypt(g3, bad).is_err());
}

#[test]
fn key_packages_must_match_the_directory_row() {
    let alice = MlsClient::new(ALICE.into()).unwrap();
    let bob = MlsClient::new(BOB.into()).unwrap();
    let mallory = MlsClient::new(MALLORY.into()).unwrap();
    // The directory says it's Bob's, but the key package names Mallory.
    let forged = PeerKeyPackage { profile_id: BOB.into(), identity_key: mallory.identity_key(), key_package: mallory.key_package().unwrap() };
    assert!(matches!(alice.create_group(vec![forged]), Err(CryptoError::BadInput { .. })));
    // Bob's key package under another signature key.
    let swapped = PeerKeyPackage { profile_id: BOB.into(), identity_key: mallory.identity_key(), key_package: bob.key_package().unwrap() };
    assert!(alice.create_group(vec![swapped]).is_err());
    // Garbage.
    let junk = PeerKeyPackage { profile_id: BOB.into(), identity_key: bob.identity_key(), key_package: vec![1, 2, 3] };
    assert!(alice.create_group(vec![junk]).is_err());
}

#[test]
fn a_welcome_with_a_stranger_is_refused() {
    let alice = MlsClient::new(ALICE.into()).unwrap();
    let bob = MlsClient::new(BOB.into()).unwrap();
    let mallory = MlsClient::new(MALLORY.into()).unwrap();
    let start = alice.create_group(vec![peer(&bob), peer(&mallory)]).unwrap();
    alice.confirm(start.group_id.clone()).unwrap();
    assert!(matches!(bob.join(start.welcome, ids(&[ALICE, BOB])), Err(CryptoError::Unauthorized { .. })));
    assert!(!bob.has_group(start.group_id));
}

#[test]
fn a_commit_adding_a_stranger_is_refused() {
    let (alice, bob, gid) = pair();
    let mallory = MlsClient::new(MALLORY.into()).unwrap();
    let c = alice.commit_changes(gid.clone(), vec![peer(&mallory)], vec![]).unwrap();
    let before = bob.epoch(gid.clone()).unwrap();
    assert!(matches!(bob.process_commit(gid.clone(), c.commit, ids(&[ALICE, BOB])), Err(CryptoError::Unauthorized { .. })));
    assert_eq!(bob.epoch(gid).unwrap(), before);
}

#[test]
fn concurrent_commits_one_wins() {
    let (alice, bob, gid) = pair();
    let all = ids(&[ALICE, BOB]);
    let a = alice.commit_changes(gid.clone(), vec![], vec![]).unwrap();
    let b = bob.commit_changes(gid.clone(), vec![], vec![]).unwrap();
    assert_eq!(a.from_epoch, b.from_epoch);
    // The server takes Alice's for this epoch and refuses Bob's. Bob drops his and applies hers.
    alice.confirm(gid.clone()).unwrap();
    bob.discard(gid.clone()).unwrap();
    assert_eq!(bob.process_commit(gid.clone(), a.commit, all).unwrap(), HandshakeOutcome::Applied);
    let ct = bob.encrypt(gid.clone(), b"in sync".to_vec()).unwrap();
    assert_eq!(alice.decrypt(gid, ct).unwrap().plaintext, b"in sync");
}

#[test]
fn state_survives_export_and_restore() {
    let (alice, bob, gid) = pair();
    let ct = alice.encrypt(gid.clone(), b"one".to_vec()).unwrap();
    let saved = bob.export_state();
    assert_eq!(saved, bob.export_state(), "export is deterministic");
    drop(bob);
    let bob = MlsClient::restore(saved).unwrap();
    assert_eq!(bob.profile_id(), BOB);
    assert_eq!(bob.decrypt(gid.clone(), ct).unwrap().plaintext, b"one");
    // Alice restored too, then both keep talking.
    let alice = MlsClient::restore(alice.export_state()).unwrap();
    let ct2 = bob.encrypt(gid.clone(), b"two".to_vec()).unwrap();
    assert_eq!(alice.decrypt(gid, ct2).unwrap().plaintext, b"two");

    assert!(MlsClient::restore(b"not a state".to_vec()).is_err());
    let mut truncated = alice.export_state();
    truncated.truncate(truncated.len() - 3);
    assert!(MlsClient::restore(truncated).is_err());
}

#[test]
fn safety_numbers_match_on_both_phones() {
    let alice = MlsClient::new(ALICE.into()).unwrap();
    let bob = MlsClient::new(BOB.into()).unwrap();
    let on_alice = safety_number(ALICE.into(), vec![alice.identity_key()], BOB.into(), vec![bob.identity_key()]).unwrap();
    let on_bob = safety_number(BOB.into(), vec![bob.identity_key()], ALICE.into(), vec![alice.identity_key()]).unwrap();
    assert_eq!(on_alice, on_bob);
    assert_eq!(on_alice.len(), 60);
    assert!(on_alice.chars().all(|c| c.is_ascii_digit()));
    // A different key for Bob (a new phone, or someone in the middle) gives a different number.
    let other = MlsClient::new(BOB.into()).unwrap();
    let changed = safety_number(ALICE.into(), vec![alice.identity_key()], BOB.into(), vec![other.identity_key()]).unwrap();
    assert_ne!(on_alice, changed);
    assert_eq!(on_alice[..30], changed[..30], "Alice's half is unchanged");
}
