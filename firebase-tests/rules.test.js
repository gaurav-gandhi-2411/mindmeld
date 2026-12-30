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
      setDoc(doc(anon, 'groups/g1'), {
        name: 'G', code: 'ABC123', createdBy: 'alice', memberUids: ['alice'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('creator can create a group with memberUids=[self]', async () => {
    await assertSucceeds(
      setDoc(doc(alice, 'groups/g1'), {
        name: 'G', code: 'ABC123', createdBy: 'alice', memberUids: ['alice'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('cannot create a group claiming someone else as creator', async () => {
    await assertFails(
      setDoc(doc(bob, 'groups/g2'), {
        name: 'G2', code: 'ZZZ999', createdBy: 'alice', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check("cannot create a group whose memberUids isn't just yourself", async () => {
    await assertFails(
      setDoc(doc(bob, 'groups/g3'), {
        name: 'G3', code: 'YYY888', createdBy: 'bob', memberUids: ['bob', 'alice'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a group name containing a control character is rejected', async () => {
    await assertFails(
      setDoc(doc(bob, 'groups/gBadName1'), {
        name: 'Fun​ Group', code: 'BAD001', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a group name containing a bidi-override character is rejected', async () => {
    await assertFails(
      setDoc(doc(bob, 'groups/gBadName2'), {
        name: 'Fun‮ Group', code: 'BAD002', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a legitimate Devanagari group name is still accepted', async () => {
    await assertSucceeds(
      setDoc(doc(bob, 'groups/gGoodName1'), {
        name: 'दोस्त गैंग', code: 'GOOD001', createdBy: 'bob', memberUids: ['bob'], createdAt: serverTimestamp(),
      }),
    );
  });
  await check('a group create with an unlisted extra top-level field is rejected', async () => {
    await assertFails(
      setDoc(doc(bob, 'groups/gExtra1'), {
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
    updateDoc(doc(db, `groups/${group}`), { memberUids: [...members, uid] });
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
    await assertFails(batch.commit());
  });
  await check('putting a code on the group document itself does not allow joining', async () => {
    await assertFails(
      updateDoc(doc(bob, 'groups/g1'), { memberUids: ['alice', 'bob'], joinCode: 'ABC123' }),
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
    await assertFails(updateDoc(doc(bob, 'groups/g4'), { memberUids: ['alice', 'bob', 'carol'] }));
  });
  await check('a member cannot remove another member while joining', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groups/g5'), {
        name: 'G5', code: 'KKK222', createdBy: 'alice', memberUids: ['alice'], createdAt: new Date(),
      });
      await setDoc(doc(ctx.firestore(), 'groups/g5/joins/bob'), { code: 'KKK222' });
    });
    await assertFails(updateDoc(doc(bob, 'groups/g5'), { memberUids: ['bob'] }));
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
    const ref = doc(bob, 'groups/gField');
    await assertFails(updateDoc(ref, { memberUids: ['alice', 'bob'], extra: 'x' }));
    await assertFails(updateDoc(ref, { memberUids: ['alice', 'bob'], createdAt: new Date(0) }));
    await assertFails(updateDoc(ref, { memberUids: ['alice', 'alice', 'bob'] }));
    await assertSucceeds(updateDoc(ref, { memberUids: arrayUnion('bob') }));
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
