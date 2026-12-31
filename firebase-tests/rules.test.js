/**
 * Firestore security rules test — 6a Social.
 *
 * Runs against the Firestore emulator (never production). Exercises every
 * acceptance-criterion-6 behavior from spec.md: read only as group member,
 * write only your own result doc in valid ranges, no editing others,
 * constrained group join.
 *
 * Run:
 *   npx firebase-tools emulators:exec --only firestore "node rules.test.js"
 * (from this directory — firebase.json here points at ../firestore.rules)
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
  collectionGroup,
  getDoc,
  getDocs,
  collection,
  query,
  where,
  serverTimestamp,
  arrayUnion,
  arrayRemove,
  increment,
  runTransaction,
} = require('firebase/firestore');

let passed = 0;
let failed = 0;

async function check(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok - ${name}`);
  } catch (e) {
    failed++;
    console.error(`  FAIL - ${name}`);
    console.error(`    ${e.message}`);
  }
}

/** The quota write that goes in the same batch as creating (step 1) or joining (step 0) a group. */
const counted = (batch, db, uid, groupId, step) =>
  batch.set(
    doc(db, 'quota', uid),
    { groups: arrayUnion(groupId), created: increment(step) },
    { merge: true },
  );

/** Creates a group the way the app does. */
const createGroup = (db, uid, groupId, data) => {
  const batch = writeBatch(db);
  batch.set(doc(db, 'groups', groupId), data);
  counted(batch, db, uid, groupId, 1);
  return batch.commit();
};

/** Changes a group as a join does, counted on the caller's quota. */
const joinWith = (db, uid, groupId, patch) => {
  const batch = writeBatch(db);
  batch.update(doc(db, 'groups', groupId), patch);
  counted(batch, db, uid, groupId, 0);
  return batch.commit();
};

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-mindmeld-rules-test',
    firestore: {
      rules: fs.readFileSync(path.resolve(__dirname, '../firestore.rules'), 'utf8'),
      host: '127.0.0.1',
      port: 8080,
    },
  });

  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users/alice'), { displayName: 'Alice', createdAt: new Date(), groupIds: [] });
    await setDoc(doc(db, 'users/bob'), { displayName: 'Bob', createdAt: new Date(), groupIds: [] });
  });

  const alice = testEnv.authenticatedContext('alice').firestore();
  const bob = testEnv.authenticatedContext('bob').firestore();
  const anon = testEnv.unauthenticatedContext().firestore();

  // ---- users/{uid} ----
  await check('unauthenticated cannot read a profile', async () => {
    await assertFails(getDoc(doc(anon, 'users/alice')));
  });
  await check('a user can create their own profile', async () => {
    await assertSucceeds(
      setDoc(doc(alice, 'users/alice'), {
        displayName: 'Alice',
        createdAt: serverTimestamp(),
        groupIds: [],
      }),
    );
  });
  await check("a user cannot write another user's profile", async () => {
    await assertFails(setDoc(doc(bob, 'users/alice'), { displayName: 'Not Alice' }, { merge: true }));
  });

  // ---- users/{uid} — charset (2026-07-11 re-audit) ----
  await check('a displayName containing a control character is rejected', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { displayName: 'Alice' }, { merge: true }),
    );
  });
  await check('a displayName containing a zero-width character is rejected', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { displayName: 'Al​ice' }, { merge: true }),
    );
  });
  await check('a displayName containing a bidi-override character is rejected', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { displayName: 'Al‮ice' }, { merge: true }),
    );
  });
  await check('a legitimate Devanagari displayName is still accepted', async () => {
    await assertSucceeds(
      setDoc(doc(alice, 'users/alice'), { displayName: 'गौरव' }, { merge: true }),
    );
  });
  await check('a legitimate accented-Latin displayName is still accepted', async () => {
    await assertSucceeds(
      setDoc(doc(alice, 'users/alice'), { displayName: 'André' }, { merge: true }),
    );
  });

  // ---- users/{uid} — extra-fields gap (2026-07-11 re-audit) ----
  await check('a write with an unlisted extra top-level field is rejected', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { displayName: 'Alice', evilField: 'payload' }, { merge: true }),
    );
  });

  // ---- users/{uid} — 6b notification fields ----
  await check('a user can opt into notifications with NO displayName at all', async () => {
    const dave = testEnv.authenticatedContext('dave').firestore();
    await assertSucceeds(
      setDoc(doc(dave, 'users/dave'), {
        fcmToken: 'tok-dave-1', notifLang: 'en', timezone: 'Asia/Kolkata',
        notifPendingAction: 'subscribe', notifUpdatedAt: serverTimestamp(),
      }),
    );
  });
  await check('a user can update just fcmToken without resending displayName', async () => {
    await assertSucceeds(
      setDoc(doc(alice, 'users/alice'), {
        fcmToken: 'tok-alice-1', notifPendingAction: 'subscribe', notifUpdatedAt: serverTimestamp(),
      }, { merge: true }),
    );
  });
  await check('unsubscribe: fcmToken/notifLang can be cleared to null', async () => {
    await assertSucceeds(
      setDoc(doc(alice, 'users/alice'), {
        fcmToken: null, notifLang: null, notifPendingAction: 'unsubscribe', notifUpdatedAt: serverTimestamp(),
      }, { merge: true }),
    );
  });
  await check('notifLang must be en or hi-en', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { notifLang: 'fr' }, { merge: true }),
    );
  });
  await check('notifPendingAction must be subscribe/unsubscribe/null', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { notifPendingAction: 'do-it-now' }, { merge: true }),
    );
  });
  await check('notifUpdatedAt cannot be backdated', async () => {
    await assertFails(
      setDoc(doc(alice, 'users/alice'), { notifUpdatedAt: new Date('2020-01-01') }, { merge: true }),
    );
  });
  await check("a user still cannot write another user's notification fields", async () => {
    await assertFails(
      setDoc(doc(bob, 'users/alice'), { fcmToken: 'stolen' }, { merge: true }),
    );
  });

  // ---- groups/{groupId} create ----
  await check('unauthenticated cannot create a group', async () => {
    await assertFails(
      createGroup(anon, 'alice', 'g1', {
        name: 'G', code: 'ABC123', createdBy: 'alice', memberUids: ['alice'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('creator can create a group with memberUids=[self]', async () => {
    await assertSucceeds(
      createGroup(alice, 'alice', 'g1', {
        name: 'G', code: 'ABC123', createdBy: 'alice', memberUids: ['alice'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('cannot create a group claiming someone else as creator', async () => {
    await assertFails(
      createGroup(bob, 'bob', 'g2', {
        name: 'G2', code: 'ZZZ999', createdBy: 'alice', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check("cannot create a group whose memberUids isn't just yourself", async () => {
    await assertFails(
      createGroup(bob, 'bob', 'g3', {
        name: 'G3', code: 'YYY888', createdBy: 'bob', memberUids: ['bob', 'alice'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a group name containing a control character is rejected', async () => {
    await assertFails(
      createGroup(bob, 'bob', 'gBadName1', {
        name: 'Fun​ Group', code: 'BAD001', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a group name containing a bidi-override character is rejected', async () => {
    await assertFails(
      createGroup(bob, 'bob', 'gBadName2', {
        name: 'Fun‮ Group', code: 'BAD002', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a legitimate Devanagari group name is still accepted', async () => {
    await assertSucceeds(
      createGroup(bob, 'bob', 'gGoodName1', {
        name: 'दोस्त गैंग', code: 'GOOD001', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a group create with an unlisted extra top-level field is rejected', async () => {
    await assertFails(
      createGroup(bob, 'bob', 'gExtra1', {
        name: 'G', code: 'EXTRA01', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
        evilField: 'payload',
      }),
    );
  });

  // ---- codes/{code} ----
  await check('creator can create the matching join code atomically', async () => {
    await assertSucceeds(setDoc(doc(alice, 'codes/ABC123'), { groupId: 'g1' }));
  });
  await check("a non-creator cannot create a code pointing at someone else's group", async () => {
    await assertFails(setDoc(doc(bob, 'codes/HACKED'), { groupId: 'g1' }));
  });
  await check('a code is immutable once created', async () => {
    await assertFails(updateDoc(doc(alice, 'codes/ABC123'), { groupId: 'g999' }));
  });
  await check('anyone signed in can resolve a code (get)', async () => {
    await assertSucceeds(getDoc(doc(bob, 'codes/ABC123')));
  });

  // ---- groups/{groupId} get/list ----
  await check('a member can get their group', async () => {
    await assertSucceeds(getDoc(doc(alice, 'groups/g1')));
  });
  await check('a non-member without the code cannot get a group, even knowing its id', async () => {
    await assertFails(getDoc(doc(bob, 'groups/g1')));
  });
  await check("a non-member's arrayContains-self query returns only their own groups (list rule)", async () => {
    await assertSucceeds(getDocs(query(collection(bob, 'groups'), where('memberUids', 'array-contains', 'bob'))));
  });

  // ---- join flow ----
  const join = (db, uid, group, members) =>
    joinWith(db, uid, group, { memberUids: [...members, uid] });
  const prove = (db, uid, group, code) => setDoc(doc(db, `groups/${group}/joins/${uid}`), { code });

  await check('joining without a code fails', async () => {
    await assertFails(join(bob, 'bob', 'g1', ['alice']));
  });
  await check('a code that does not exist is refused, and joining still fails', async () => {
    await assertFails(prove(bob, 'bob', 'g1', 'WRONG1'));
    await assertFails(join(bob, 'bob', 'g1', ['alice']));
  });
  await check("another group's valid code is refused, and joining still fails", async () => {
    await assertSucceeds(setDoc(doc(bob, 'codes/GOOD001'), { groupId: 'gGoodName1' }));
    await assertFails(prove(bob, 'bob', 'g1', 'GOOD001'));
    await assertFails(join(bob, 'bob', 'g1', ['alice']));
  });
  await check('proving and joining in one batch with a wrong code fails', async () => {
    const batch = writeBatch(bob);
    batch.set(doc(bob, 'groups/g1/joins/bob'), { code: 'WRONG1' });
    batch.update(doc(bob, 'groups/g1'), { memberUids: ['alice', 'bob'] });
    counted(batch, bob, 'bob', 'g1', 0);
    await assertFails(batch.commit());
  });
  await check('putting a code on the group document itself does not allow joining', async () => {
    await assertFails(
      joinWith(bob, 'bob', 'g1', { memberUids: ['alice', 'bob'], joinCode: 'ABC123' }),
    );
  });
  await check('malformed proofs are refused', async () => {
    await assertFails(prove(bob, 'bob', 'g1', 42));
    await assertFails(prove(bob, 'bob', 'g1', ''));
    await assertFails(prove(bob, 'bob', 'g1', 'ABC123/x/y'));
    await assertFails(setDoc(doc(bob, 'groups/g1/joins/bob'), {}));
    await assertFails(setDoc(doc(bob, 'groups/g1/joins/bob'), { code: 'ABC123', extra: 1 }));
  });
  await check('signed-out callers cannot prove, read or join', async () => {
    await assertFails(prove(anon, 'bob', 'g1', 'ABC123'));
    await assertFails(getDoc(doc(anon, 'groups/g1')));
    await assertFails(join(anon, 'bob', 'g1', ['alice']));
  });
  await check('nobody can write a proof for someone else', async () => {
    await assertFails(prove(alice, 'bob', 'g1', 'ABC123'));
  });
  await check('with the right code a user can preview, and nobody can read the proof', async () => {
    await assertSucceeds(prove(bob, 'bob', 'g1', 'ABC123'));
    await assertSucceeds(getDoc(doc(bob, 'groups/g1')));
    await assertFails(getDoc(doc(bob, 'groups/g1/joins/bob')));
    await assertFails(getDoc(doc(alice, 'groups/g1/joins/bob')));
    await assertFails(getDocs(collection(alice, 'groups/g1/joins')));
  });
  await check('one person\'s proof does not let another person in', async () => {
    const erin = testEnv.authenticatedContext('erin').firestore();
    await assertFails(getDoc(doc(erin, 'groups/g1')));
    await assertFails(join(erin, 'erin', 'g1', ['alice']));
  });
  await check('with the right code a user can add their own uid, clearing the proof', async () => {
    const batch = writeBatch(bob);
    batch.update(doc(bob, 'groups/g1'), { memberUids: ['alice', 'bob'] });
    batch.delete(doc(bob, 'groups/g1/joins/bob'));
    counted(batch, bob, 'bob', 'g1', 0);
    await assertSucceeds(batch.commit());
    await assertSucceeds(getDoc(doc(bob, 'groups/g1')));
  });
  await check('someone who left cannot read or rejoin without the code', async () => {
    const fay = testEnv.authenticatedContext('fay').firestore();
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/gLeft'), {
        name: 'L', code: 'LEFT01', createdBy: 'alice', memberUids: ['alice', 'fay'], createdAt: new Date(),
      });
    });
    await assertSucceeds(updateDoc(doc(fay, 'groups/gLeft'), { memberUids: ['alice'] }));
    await assertFails(getDoc(doc(fay, 'groups/gLeft')));
    await assertFails(join(fay, 'fay', 'gLeft', ['alice']));
  });
  await check("a user cannot add someone else's uid while joining", async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/g4'), {
        name: 'G4', code: 'JJJ111', createdBy: 'alice', memberUids: ['alice'], createdAt: new Date(),
      });
      await setDoc(doc(ctx.firestore(), 'groups/g4/joins/bob'), { code: 'JJJ111' });
    });
    await assertFails(joinWith(bob, 'bob', 'g4', { memberUids: ['alice', 'bob', 'carol'] }));
  });
  await check('a member cannot remove another member while joining', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/g5'), {
        name: 'G5', code: 'KKK222', createdBy: 'alice', memberUids: ['alice'], createdAt: new Date(),
      });
      await setDoc(doc(ctx.firestore(), 'groups/g5/joins/bob'), { code: 'KKK222' });
    });
    await assertFails(joinWith(bob, 'bob', 'g5', { memberUids: ['bob'] }));
  });

  // ---- self-removal / leave-group flow (2026-07-11 data-deletion re-audit) ----
  await check('a member CAN remove ONLY their own uid from memberUids (leave group)', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/g6'), {
        name: 'G6', code: 'LLL333', createdBy: 'alice', memberUids: ['alice', 'bob'], createdAt: new Date(),
      });
    });
    await assertSucceeds(updateDoc(doc(bob, 'groups/g6'), { memberUids: ['alice'] }));
  });
  await check('a member cannot remove someone ELSE while "leaving" (self-removal must be self-only)', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/g7'), {
        name: 'G7', code: 'MMM444', createdBy: 'alice', memberUids: ['alice', 'bob'], createdAt: new Date(),
      });
    });
    await assertFails(updateDoc(doc(bob, 'groups/g7'), { memberUids: ['bob'] }));
  });
  await check('leaving cannot evict others by repeating a uid in the list', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/gDup'), {
        name: 'D', code: 'DUP001', createdBy: 'alice', memberUids: ['alice', 'bob', 'carol'], createdAt: new Date(),
      });
    });
    await assertFails(updateDoc(doc(bob, 'groups/gDup'), { memberUids: ['alice', 'alice'] }));
    await assertSucceeds(updateDoc(doc(bob, 'groups/gDup'), { memberUids: arrayRemove('bob') }));
  });
  await check('joining cannot change or add any other field', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/gField'), {
        name: 'F', code: 'FLD001', createdBy: 'alice', memberUids: ['alice'], createdAt: new Date(),
      });
      await setDoc(doc(ctx.firestore(), 'groups/gField/joins/bob'), { code: 'FLD001' });
    });
    const attempt = (patch) => joinWith(bob, 'bob', 'gField', patch);
    await assertFails(attempt({ memberUids: ['alice', 'bob'], extra: 'x' }));
    await assertFails(attempt({ memberUids: ['alice', 'bob'], createdAt: new Date(0) }));
    await assertFails(attempt({ memberUids: ['alice', 'alice', 'bob'] }));
    await assertSucceeds(attempt({ memberUids: arrayUnion('bob') }));
  });
  await check('self-removal cannot also change the group name/code/createdBy', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/g8'), {
        name: 'G8', code: 'NNN555', createdBy: 'alice', memberUids: ['alice', 'bob'], createdAt: new Date(),
      });
    });
    await assertFails(
      updateDoc(doc(bob, 'groups/g8'), { memberUids: ['alice'], name: 'Hijacked' }),
    );
  });

  // ---- results/{uid} ----
  const today = '2026-07-06';
  await check('a member can create their own result with valid fields', async () => {
    await assertSucceeds(
      setDoc(doc(bob, `groups/g1/days/${today}/results/bob`), {
        uid: 'bob', displayName: 'Bob', outcome: 'win', guessesUsed: 5, par: 6,
        scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('a non-member cannot create a result in that group', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users/carol'), { displayName: 'Carol', createdAt: new Date(), groupIds: [] });
    });
    const carol = testEnv.authenticatedContext('carol').firestore();
    await assertFails(
      setDoc(doc(carol, `groups/g1/days/${today}/results/carol`), {
        uid: 'carol', displayName: 'Carol', outcome: 'win', guessesUsed: 5, par: 6,
        scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('a member cannot write a result doc for another uid', async () => {
    await assertFails(
      setDoc(doc(bob, `groups/g1/days/${today}/results/alice`), {
        uid: 'alice', displayName: 'Alice', outcome: 'win', guessesUsed: 5, par: 6,
        scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('displayName must match your own profile (no forging)', async () => {
    await assertFails(
      setDoc(doc(alice, `groups/g1/days/${today}/results/alice`), {
        uid: 'alice', displayName: 'Not Alice', outcome: 'win', guessesUsed: 5, par: 6,
        scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('guessesUsed out of range is rejected', async () => {
    await assertFails(
      setDoc(doc(alice, `groups/g1/days/${today}/results/alice`), {
        uid: 'alice', displayName: 'Alice', outcome: 'win', guessesUsed: 0, par: 6,
        scoreVsPar: -6, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('par must be > 0', async () => {
    await assertFails(
      setDoc(doc(alice, `groups/g1/days/${today}/results/alice`), {
        uid: 'alice', displayName: 'Alice', outcome: 'win', guessesUsed: 5, par: 0,
        scoreVsPar: 5, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('outcome must be win or loss', async () => {
    await assertFails(
      setDoc(doc(alice, `groups/g1/days/${today}/results/alice`), {
        uid: 'alice', displayName: 'Alice', outcome: 'draw', guessesUsed: 5, par: 6,
        scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check('a result is CREATE-ONLY — overwriting your own result fails', async () => {
    await assertFails(
      setDoc(doc(bob, `groups/g1/days/${today}/results/bob`), {
        uid: 'bob', displayName: 'Bob', outcome: 'loss', guessesUsed: 12, par: 6,
        scoreVsPar: 6, lang: 'en', finishedAt: serverTimestamp(),
      }),
    );
  });
  await check("a member can list/read the day's results", async () => {
    await assertSucceeds(getDocs(collection(bob, `groups/g1/days/${today}/results`)));
  });
  // The app asks this after a failed post, to tell "already there" from "not sent".
  await check('a member can read one result, whether or not it exists; a non-member cannot', async () => {
    assert.equal((await assertSucceeds(getDoc(doc(bob, `groups/g1/days/${today}/results/bob`)))).exists(), true);
    assert.equal((await assertSucceeds(getDoc(doc(bob, 'groups/g1/days/2020-01-01/results/bob')))).exists(), false);
    const carol = testEnv.authenticatedContext('carol').firestore();
    await assertFails(getDoc(doc(carol, 'groups/g1/days/2020-01-01/results/carol')));
  });
  await check('a non-member cannot read the day\'s results (spoiler safety at the rules layer)', async () => {
    const carol = testEnv.authenticatedContext('carol').firestore();
    await assertFails(getDocs(collection(carol, `groups/g1/days/${today}/results`)));
  });
  await check('a result create with an unlisted extra top-level field is rejected', async () => {
    await assertFails(
      setDoc(doc(alice, `groups/g1/days/${today}/results/aliceExtra`), {
        uid: 'aliceExtra', displayName: 'Alice', outcome: 'win', guessesUsed: 5, par: 6,
        scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(), evilField: 'payload',
      }),
    );
  });

  // ---- data deletion (Play/GDPR) — 2026-07-11 ----
  await check('a user CAN delete their own users/{uid} doc', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users/erin'), { displayName: 'Erin', createdAt: new Date(), groupIds: [] });
    });
    const erin = testEnv.authenticatedContext('erin').firestore();
    await assertSucceeds(deleteDoc(doc(erin, 'users/erin')));
  });
  await check("a user CANNOT delete another uid's users/{uid} doc", async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users/frank'), { displayName: 'Frank', createdAt: new Date(), groupIds: [] });
    });
    await assertFails(deleteDoc(doc(bob, 'users/frank')));
  });
  await check('a user CAN delete their own past result doc', async () => {
    await assertSucceeds(deleteDoc(doc(bob, `groups/g1/days/${today}/results/bob`)));
  });
  await check("a user CANNOT delete another member's result doc", async () => {
    await assertFails(deleteDoc(doc(bob, `groups/g1/days/${today}/results/alice`)));
  });
  await check('delete-my-data: a batch over many dates works, including dates with no result', async () => {
    const batch = writeBatch(bob);
    for (const d of ['2026-06-12', '2026-06-13', today]) batch.delete(doc(bob, `groups/g1/days/${d}/results/bob`));
    await assertSucceeds(batch.commit());
  });
  await check('a collection-group query over results is denied, so the app must delete by path', async () => {
    await assertFails(getDocs(query(collectionGroup(bob, 'results'), where('uid', '==', 'bob'))));
  });
  await check('the group itself still cannot be deleted (only self-removal from memberUids is allowed)', async () => {
    await assertFails(deleteDoc(doc(alice, 'groups/g1')));
  });

  // ---- limits per account ----
  const ids = (n) => Array.from({ length: n }, (_, i) => `x${i}`);
  const group = (uid, extra = {}) => ({
    name: 'G', code: 'LIM001', createdBy: uid, memberUids: [uid], createdAt: serverTimestamp(), ...extra,
  });
  const seed = (docs) =>
    testEnv.withSecurityRulesDisabled(async (ctx) => {
      for (const [p, data] of Object.entries(docs)) await setDoc(doc(ctx.firestore(), p), data);
    });
  const as = (uid) => testEnv.authenticatedContext(uid).firestore();
  /** A group owned by alice with these members, and a join proof for each name in `proved`. */
  const seedGroup = async (gid, members, proved = []) => {
    await seed({ [`groups/${gid}`]: group('alice', { memberUids: members }) });
    await seed(Object.fromEntries(proved.map((u) => [`groups/${gid}/joins/${u}`, { code: 'LIM001' }])));
  };
  const setQuota = (uid, data) => setDoc(doc(as(uid), 'quota', uid), data);

  await check('the old app\'s writes cannot create or join a group', async () => {
    await seedGroup('old1', ['alice'], ['ola']);
    const ola = as('ola');
    await assertFails(setDoc(doc(ola, 'groups/old2'), group('ola')));
    const batch = writeBatch(ola);
    batch.update(doc(ola, 'groups/old1'), { memberUids: arrayUnion('ola') });
    batch.delete(doc(ola, 'groups/old1/joins/ola'));
    await assertFails(batch.commit());
  });
  await check('a create must list exactly this group and count it once', async () => {
    const cy = as('cy');
    const attempt = (quota, gid = 'c1') => {
      const batch = writeBatch(cy);
      batch.set(doc(cy, 'groups', gid), group('cy'));
      batch.set(doc(cy, 'quota/cy'), quota);
      return batch.commit();
    };
    await assertFails(attempt({ groups: ['c1'], created: 0 }));
    await assertFails(attempt({ groups: ['c1'], created: 2 }));
    await assertFails(attempt({ groups: [], created: 1 }));
    await assertSucceeds(attempt({ groups: ['c1'], created: 1 }));
  });
  await check('one count cannot cover two new groups in one batch', async () => {
    const di = as('di');
    const batch = writeBatch(di);
    for (const gid of ['d1', 'd2']) {
      batch.set(doc(di, 'groups', gid), group('di'));
      batch.set(doc(di, 'quota/di'), { groups: arrayUnion(gid), created: 1 }, { merge: true });
    }
    await assertFails(batch.commit());
  });
  await check('one count covers one group, even when another id is already listed', async () => {
    await seed({ 'quota/dee': { groups: ['was'], created: 0 } });
    const dee = as('dee');
    const batch = writeBatch(dee);
    batch.set(doc(dee, 'groups/was'), group('dee'));
    batch.set(doc(dee, 'groups/new'), group('dee'));
    batch.set(doc(dee, 'quota/dee'), { groups: ['was', 'new'], created: 1 });
    await assertFails(batch.commit());
  });
  await check('an account creates its 20th group, not its 21st', async () => {
    await seed({ 'quota/ed': { groups: [], created: 19 } });
    await assertSucceeds(createGroup(as('ed'), 'ed', 'e20', group('ed')));
    await assertFails(createGroup(as('ed'), 'ed', 'e21', group('ed')));
  });
  await check('an account joins its 20th group, not its 21st, and cannot create one either', async () => {
    await seed({ 'quota/fi': { groups: ids(19), created: 0 } });
    await seedGroup('f20', ['alice'], ['fi']);
    await seedGroup('f21', ['alice'], ['fi']);
    const fi = as('fi');
    await assertSucceeds(joinWith(fi, 'fi', 'f20', { memberUids: arrayUnion('fi') }));
    await assertFails(joinWith(fi, 'fi', 'f21', { memberUids: arrayUnion('fi') }));
    await assertFails(createGroup(fi, 'fi', 'f22', group('fi')));
  });
  await check('a join needs the group on the list; a listed one can be rejoined when full', async () => {
    await seed({ 'quota/gu': { groups: ids(19), created: 0 } });
    await seedGroup('j1', ['alice'], ['gu']);
    const gu = as('gu');
    await assertFails(updateDoc(doc(gu, 'groups/j1'), { memberUids: arrayUnion('gu') }));
    await seed({ 'quota/gu': { groups: [...ids(19), 'j1'], created: 0 } });
    await assertSucceeds(updateDoc(doc(gu, 'groups/j1'), { memberUids: arrayUnion('gu') }));
  });

  await check('only the owner reads the quota document; nobody lists or deletes it', async () => {
    await seed({ 'quota/hal': { groups: [], created: 3 } });
    await assertSucceeds(getDoc(doc(as('hal'), 'quota/hal')));
    await assertFails(getDoc(doc(bob, 'quota/hal')));
    await assertFails(getDoc(doc(anon, 'quota/hal')));
    await assertFails(getDocs(collection(as('hal'), 'quota')));
    await assertFails(deleteDoc(doc(as('hal'), 'quota/hal')));
  });
  await check('nobody writes another account\'s quota', async () => {
    await assertFails(setDoc(doc(bob, 'quota/ivy'), { groups: [], created: 0 }));
    await seed({ 'quota/ivy': { groups: [], created: 0 } });
    await assertFails(setDoc(doc(bob, 'quota/ivy'), { groups: [], created: 1 }));
  });
  await check('the quota document keeps its shape and bounds', async () => {
    await assertFails(setQuota('jo', { groups: [], created: -1 }));
    await assertFails(setQuota('jo', { groups: [], created: 0.5 }));
    await assertFails(setQuota('jo', { groups: [], created: 21 }));
    await assertFails(setQuota('jo', { groups: [], created: 0, extra: 1 }));
    await assertSucceeds(setQuota('jo', { groups: [], created: 2 }));
    await assertFails(setQuota('jo', { groups: [], created: 1 }));
    await seed({ 'quota/jo': { groups: ids(21), created: 2 } });
    await assertFails(setQuota('jo', { groups: ids(21), created: 3 }));
  });
  await check('the list gains only a group the account is in, one at a time', async () => {
    await seedGroup('k1', ['alice', 'kit']);
    await seedGroup('k2', ['alice', 'kit']);
    await seedGroup('k3', ['alice']);
    await assertFails(setQuota('kit', { groups: ['k3'], created: 0 }));
    await assertFails(setQuota('kit', { groups: ['nothing'], created: 0 }));
    await assertFails(setQuota('kit', { groups: ['k1', 'k3'], created: 0 }));
    await assertSucceeds(setQuota('kit', { groups: ['k1'], created: 0 }));
    await assertFails(setQuota('kit', { groups: ['k1', 'k3'], created: 0 }));
    await assertSucceeds(setQuota('kit', { groups: ['k1', 'k2'], created: 0 }));
  });
  await check('the list loses only a group the account has left, one at a time', async () => {
    await seedGroup('l1', ['alice', 'lou']);
    await seedGroup('l2', ['alice']);
    await seed({ 'quota/lou': { groups: ['l1', 'l2', 'gone'], created: 0 } });
    await assertFails(setQuota('lou', { groups: ['l2', 'gone'], created: 0 }));
    await assertFails(setQuota('lou', { groups: ['l1'], created: 0 }));
    await assertFails(setQuota('lou', { groups: ['gone'], created: 0 }));
    await assertSucceeds(setQuota('lou', { groups: ['l1', 'gone'], created: 0 }));
    await assertSucceeds(setQuota('lou', { groups: ['l1'], created: 0 }));
    const lou = as('lou');
    const batch = writeBatch(lou);
    batch.update(doc(lou, 'groups/l1'), { memberUids: arrayRemove('lou') });
    batch.update(doc(lou, 'quota/lou'), { groups: arrayRemove('l1') });
    await assertSucceeds(batch.commit());
  });

  await check('existing members keep everything, with no or a full quota document', async () => {
    const day = 'groups/m0/days/2026-07-06/results';
    for (let i = 0; i < 25; i++) await seedGroup(`m${i}`, ['alice', 'mo', 'nia']);
    await seed({
      'users/mo': { displayName: 'Mo', createdAt: new Date(), groupIds: [] },
      'quota/nia': { groups: ids(20), created: 20 },
    });
    const mo = as('mo');
    await assertSucceeds(getDoc(doc(mo, 'groups/m0')));
    const mine = query(collection(mo, 'groups'), where('memberUids', 'array-contains', 'mo'));
    assert.equal((await assertSucceeds(getDocs(mine))).size, 25);
    await assertSucceeds(setDoc(doc(mo, `${day}/mo`), {
      uid: 'mo', displayName: 'Mo', outcome: 'win', guessesUsed: 5, par: 6,
      scoreVsPar: -1, lang: 'en', finishedAt: serverTimestamp(),
    }));
    await assertSucceeds(getDocs(collection(mo, day)));
    // Delete my data, as the old app does it.
    await assertSucceeds(deleteDoc(doc(mo, `${day}/mo`)));
    await assertSucceeds(updateDoc(doc(mo, 'groups/m0'), { memberUids: arrayRemove('mo') }));
    await assertSucceeds(deleteDoc(doc(mo, 'users/mo')));
    await assertSucceeds(updateDoc(doc(as('nia'), 'groups/m0'), { memberUids: arrayRemove('nia') }));
    await assertSucceeds(createGroup(mo, 'mo', 'mNew', group('mo')));
  });

  // ---- "Leave group" ----
  // Already covered above: a member removes only their own uid (g6); removing someone else (g7);
  // changing another field while leaving (g8); freeing a quota place while still a member (l1).

  /** The app's one transaction for leaving: own results, and the membership unless `member` is null. */
  const leaveWrites = (db, uid, gid, dates, member = uid) =>
    runTransaction(
      db,
      async (tx) => {
        for (const d of dates) tx.delete(doc(db, `groups/${gid}/days/${d}/results/${uid}`));
        if (member) tx.update(doc(db, 'groups', gid), { memberUids: arrayRemove(member) });
      },
      { maxAttempts: 1 },
    );
  /** Leaves as the app does: that transaction, then the two lists. */
  const leave = async (db, uid, gid) => {
    await leaveWrites(db, uid, gid, ['2026-06-12', today]);
    await updateDoc(doc(db, 'quota', uid), { groups: arrayRemove(gid) });
    await updateDoc(doc(db, 'users', uid), { groupIds: arrayRemove(gid) });
  };
  const seedPlayer = (uid, quota) =>
    seed({
      [`users/${uid}`]: { displayName: uid, createdAt: new Date(), groupIds: Object.values(quota.groups) },
      [`quota/${uid}`]: quota,
    });
  const read = async (path) => {
    let data;
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      data = (await getDoc(doc(ctx.firestore(), path))).data();
    });
    return data;
  };
  const myGroups = (uid) =>
    getDocs(query(collection(as(uid), 'groups'), where('memberUids', 'array-contains', uid)));

  await check('leaving deletes own results, the membership and both list entries', async () => {
    await seedGroup('v1', ['alice', 'val']);
    await seedPlayer('val', { groups: ['v1'], created: 3 });
    await seed({ [`groups/v1/days/${today}/results/val`]: { uid: 'val' } });
    await assertSucceeds(leave(as('val'), 'val', 'v1'));
    assert.equal(await read(`groups/v1/days/${today}/results/val`), undefined);
    assert.deepEqual((await read('groups/v1')).memberUids, ['alice']);
    assert.deepEqual(await read('quota/val'), { groups: [], created: 3 });
    assert.deepEqual((await read('users/val')).groupIds, []);
    await assertFails(getDocs(collection(as('val'), `groups/v1/days/${today}/results`)));
  });
  await check('the creator can leave, and the group carries on for the others', async () => {
    await seedGroup('v2', ['alice', 'wes']);
    await seedPlayer('alice', { groups: ['v2'], created: 1 });
    await assertSucceeds(leave(alice, 'alice', 'v2'));
    await assertSucceeds(getDoc(doc(as('wes'), 'groups/v2')));
    await assertSucceeds(getDocs(collection(as('wes'), `groups/v2/days/${today}/results`)));
  });
  await check('the last member can leave, and can come back with the code', async () => {
    await seedGroup('v3', ['xan']);
    await seed({ 'codes/LIM001': { groupId: 'v3' } });
    await seedPlayer('xan', { groups: ['v3'], created: 1 });
    const xan = as('xan');
    await assertSucceeds(leave(xan, 'xan', 'v3'));
    assert.deepEqual((await read('groups/v3')).memberUids, []);
    assert.equal((await assertSucceeds(myGroups('xan'))).size, 0);
    await assertFails(getDoc(doc(xan, 'groups/v3')));
    await assertSucceeds(prove(xan, 'xan', 'v3', 'LIM001'));
    await assertSucceeds(join(xan, 'xan', 'v3', []));
    assert.equal((await assertSucceeds(myGroups('xan'))).size, 1);
  });
  await check('at 20 groups, leaving one lets another be joined', async () => {
    const twenty = [...ids(19), 'v4'];
    await seedGroup('v4', ['alice', 'yan']);
    await seedGroup('v5', ['alice'], ['yan']);
    await seedPlayer('yan', { groups: twenty, created: 0 });
    const yan = as('yan');
    await assertFails(join(yan, 'yan', 'v5', ['alice']));
    await assertSucceeds(leave(yan, 'yan', 'v4'));
    await assertSucceeds(join(yan, 'yan', 'v5', ['alice']));
  });
  await check('nobody leaves a group they are not in, or takes another member with them', async () => {
    await seedGroup('v6', ['alice', 'zed', 'bob']);
    await assertFails(updateDoc(doc(as('carol'), 'groups/v6'), { memberUids: arrayRemove('carol') }));
    await assertFails(updateDoc(doc(bob, 'groups/v6'), { memberUids: arrayRemove('bob', 'zed') }));
  });

  await check('a full-size leave stays within the limits on rule lookups', async () => {
    await seedGroup('v7', ['alice', 'max']);
    const dates = Array.from({ length: 500 }, (_, i) =>
      new Date(Date.UTC(2026, 5, 12 + i)).toISOString().slice(0, 10));
    await assertSucceeds(leaveWrites(as('max'), 'max', 'v7', dates, null));
    await assertSucceeds(leaveWrites(as('max'), 'max', 'v7', dates.slice(1)));
    assert.deepEqual((await read('groups/v7')).memberUids, ['alice']);
  });
  await check('a refused leave deletes nothing', async () => {
    await seedGroup('v8', ['alice', 'ned']);
    await seed({ [`groups/v8/days/${today}/results/ned`]: { uid: 'ned' } });
    await assertFails(leaveWrites(as('ned'), 'ned', 'v8', [today], 'alice'));
    assert.deepEqual(await read(`groups/v8/days/${today}/results/ned`), { uid: 'ned' });
  });

  // ---- default deny ----
  await check('an unlisted collection is denied by default', async () => {
    await assertFails(setDoc(doc(alice, 'somethingElse/doc1'), { a: 1 }));
  });

  await testEnv.cleanup();

  console.log(`\n${passed} passed, ${failed} failed`);
  if (failed > 0) process.exitCode = 1;
}

main().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
