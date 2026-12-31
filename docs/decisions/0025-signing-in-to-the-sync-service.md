# 0025: Signing in to the sync service

- **Status:** Accepted as part of the sync plan. Built, tested on one Mac with a made-up passkey, and changed after [eight rounds of independent review](#what-the-independent-review-changed). Real passkeys and real devices come with the first deploy.
- **Date:** 2026-12-29
- **Deciders:** owner, Claude
- **Builds on:** [0024](0024-sync-through-cloudflare-d1.md), which chose a passkey, and [0018](0018-encryption-keys-and-recovery-code.md), whose locked copy of the keys now travels through the service.

## Context
The sync service will sit on the open internet with everything the owner writes. Encryption already keeps strangers from reading it. The login must keep them from writing, erasing or even looking.

One person uses it, on a few Apple devices. So there are no accounts to make, no passwords to reset and nobody to email.

## Options
| | For | Against |
|---|---|---|
| **A password** | Works anywhere | Can be guessed, reused or phished, and the service needs a way to reset it |
| **Sign in with Apple** | One tap | Apple's servers decide who gets in, and the service depends on them |
| **A passkey for every request** | Nothing else to keep | Face ID at each sync, and none in the background |
| **A passkey once, then a session token** | Common, simple | Whoever copies the token is the device |
| **A passkey once, then a key that never leaves the device** | A copied request is worth nothing after 10 minutes. No token exists to steal. | Each request needs a signature. That took 8 ms at the median on a Mac. |

## Decision
**A passkey lets a device in once. From then on, the device signs every request with a key of its own, which its Secure Enclave made and never gives out.**

### Getting in
1. **A setup code makes the passkey.** The owner makes the code on their Mac, which takes their Cloudflare login. It works for an hour, on one device.
2. **iCloud Keychain brings the passkey** to the owner's other devices, and each signs in with it once.
3. **The passkey signs the device's own key.** So what it signed lets in that device and no other, and a stolen copy of a sign-in is useless.

The service checks the code before Apple's sheet shows, so the owner never makes a passkey for a code that they mistyped.

**A device keeps its key until the service says that it was removed.** Until then, or until the code ends, it can use its setup code again. So whatever answers get lost, a device is listed once, and no code is wasted. After a removal, the passkey gets it in again.

### Staying in
- **A signature covers** the service's host, the path, the time and the body. The service refuses one that's over 10 minutes from its own clock.
- **The time that counts is when the whole request has arrived.** Otherwise a device could hold one open, and finish it after the owner has removed that device.
- **The service keeps no list of used requests.** Everything a device can ask is safe to repeat, and such a list would cost a write for each check.
- **The service remembers who removed a device.** Only then can that device tell the owner's own sign-out from another device's, because the answer to its own can get lost.
- **Any device can remove another.** The service then refuses its key for good. What the removed device already has stays on it, because nothing the service says may destroy data. For a lost device, that's Find My's job.
- **Today tells of each new device,** on every other one, until the owner has seen the list. So a sign-in that wasn't theirs doesn't go unseen. Each device remembers which others the owner has seen, and asks for the list once an hour while it syncs.

### Choices that aren't obvious
- **One passkey counts at a time.** Another setup code replaces it, for an owner who lost it or fears that someone has it. One owner needs no more, and a list of passkeys would need a screen of its own.
- **The service says which passkey counts,** and iCloud Keychain keeps them all. It holds one passkey for each account at a site. If every passkey had the same account, a new one would take the place of the last, though the service may never hear of the new one. So each passkey gets an account of its own, and it doesn't matter which request arrives last. An owner who used three setup codes sees three passkeys in Apple's Passwords app. They should leave them, because the last one made isn't always the one that counts, and nothing there says which one is. If it's gone, another setup code makes a new one, and devices that are in stay in.
- **The service learns only `mac`, `iphone` or `ipad`.** A device's name often holds its owner's.
- **The login has a database of its own.** Putting the owner's data back in time then never brings back a removed device or an old recovery code.
- **The deployed code has no way around the login.** Tests and local tools sign in through a stand-in that lives with the tests and answers only on the same computer.
- **Only the service's own words sign a device out.** A hotel's network can also answer 401. The device treats that as a failure and tries again.

### The locked copies of the keys
- **They live with the login,** not among the synced items. A new device needs them before it has the key that opens and checks those.
- **Devices sign them,** once with every key inside that they have. A device with only one of those keys can then check the copy too. Without signatures, someone who broke in could put in a fake, every device would take it, and the owner's recovery code would open nothing. A device without a key can't check them, so it saves a copy only once the owner's code has opened it.
- **A copy goes only once another one was made to replace it, and holds all of its keys.** Each copy names those that its code replaces, and the owner's key signs that list. A list says what the owner's device knew. A date says only what its clock showed, so dates never decide which copy counts.
- **A copy that goes leaves its list to the one that replaced it.** So a code that was replaced stays replaced, also when a device that was off for months comes back with its copy.
- **Two codes made without knowing of each other both work.** Two devices can each make one without a connection, and only the owner knows which code they kept. Neither is taken from them. Their next code replaces both.
- **A new code names only copies that its device could check.** One that it can't check holds a key that this device lacks, so the new copy couldn't replace it anyway. Or someone else wrote it, and then it must not get into a signed list.
- **The service keeps each signature in a row of its own,** and a device touches only what its own keys signed. Two devices with different keys may know different things about the same copy. In a shared row, each would keep undoing the other's work.
- **The service keeps every copy until a device removes it.** A single slot would be simpler. But then something planted there, or made too early, would keep the owner's real copy out, and a new device would find nothing that the code opens. Now that device tries the code on each copy.
- **The service can tell a device that another one came first.** That device then waits for the key instead of asking the owner. The very first one still asks, because Atrium may have been used before it could sync.

## What the independent review changed
Reviewers got the code and this ADR, each on their own, and tried to break both ends. They ran every attack against the real service on a Mac.

**The first round,** by three reviewers:

| What they did | What changed |
|---|---|
| Sent a request's headers, waited until the device was removed or the setup code had ended, then sent the rest. It was answered. | The clock is read once the whole request is there, and a device whose request took its time is looked up again. |
| Made a recovery code on a device whose clock was ahead, then a newer one on another device. The older one won, and nobody was told. | A device looks at the service before it saves a new code. If it couldn't, Today asks for another one. |
| Wrote something into the service's one slot that no device could check. It stayed there, and the owner's code opened nothing on a new device. | The service keeps every copy, and a new device tries them all. |
| Lost the answer to a sign-in, then used a setup code. Atrium said that it had worked, but the old passkey was still the one that counted. | Atrium goes through with the setup code. |
| Told a device that had lost its key that it was the first. It offered to make a second key. | A device with a locked copy of its own had a key once, so it waits. |

**The second round,** by one more reviewer, was about what the first had changed:

| What they did | What changed |
|---|---|
| Made a code offline on a device whose clock was ahead, then the newest one on another device. When the first came online, its older code replaced the newest without a word. | A device saves which copies a new code was made to replace. Anything else is a dispute, whichever one counts as later. |
| Used a setup code after a sign-in whose answer was lost, and let Apple's sheet time out or the request get lost. Atrium said that it had worked, but the old passkey still counted. | A code counts as done only if the service says that this very device used this very code. |
| Changed the date or the signature beside the only locked copy. A new device got its key with the owner's code, then threw the copy away. | The device keeps the copy that the code opened, and signs it again. |
| Let the keychain fail between the first and the second of two keys. Atrium looked finished, and a new code would have dropped the second key. | Atrium says that a key is missing, and the same code brings it. |
| Planted sixteen copies, which hid the owner's from a new device. | Nothing. Whoever can plant them can also delete the owner's. The next of the owner's devices that looks puts it back. |

**The third round,** by a reviewer who hadn't seen the others' work, was about the rules that the first two had left behind. Those let the later copy win, and asked the owner when a device couldn't tell which one that was:

| What they did | What changed |
|---|---|
| Set the date beside the newest copy to 0. The next device to look dropped the copy of the owner's newest code, without a word. | Dates decide nothing. |
| Made a code on a device that lacked a key which only an unchecked copy held. The new copy took the last one of that key away. | A device keeps every copy that still counts, not one. |
| Settled two codes on another device. On the first, the notice about them never went away. | There's nothing to settle. Both codes work. |
| Let a setup code run out before its answer came. Atrium said that it had worked. | The service says whether that very device used that very code. |
| Typed a working code that doesn't cover the missing key. Atrium said nothing at all. | It says that the code works, and that an older one may bring the key. |

All of these but the last two came from deciding by dates, and from keeping one copy on each device. So that part was designed again instead of patched, and the notice about two codes is gone.

The reviewers' attacks then ran again on the new design. One got through: someone changed the signature beside a copy into one that no device can check, and the device that held that copy left it so. The owner's other devices never learned of its code. Now it puts the copy back. Atrium's own random histories have such an attacker too, in every other one.

**The fourth round,** by another reviewer who started fresh, was about the new design and both ends of the login:

| What they did | What changed |
|---|---|
| Signed a copy of two keys with the older one. A device that had only the younger one could never check it, and offered it to the service again at every look. | Every key inside signs the copy. |
| Backed up a device whose two codes covered different keys. One of the codes opened nothing in the file. | Every key of the device opens the file. |
| Restored a backup. The device had forgotten which codes were replaced, so an old one could count again. | The backup holds those lists. |
| Changed the passkey, then typed the older setup code again. Atrium said that it had worked. | A code counts as done only while its passkey is the one that counts. |
| Used a setup code whose answer was lost, waited a day, and tried again. Atrium called it wrong. Another code then listed the same iPhone twice. | The service keeps the code that made the passkey, and the device always asks about the key it has. |
| Typed another device's new code without a connection. Atrium called it wrong. | It says to connect first. |
| Lost the answer to a sign-out. When another device then removed this one, it looked like the owner's own sign-out. | Once the service answers anything else, the failed sign-out is forgotten. |
| Made a new code while a key was missing. Atrium didn't say that the old code was still needed. | It says so. |
| Spoiled the signatures beside the newest copy and put back an older one. With no other device left, the older code worked again. | Nothing. It's in the limits below. |

**The fifth round,** by one more reviewer who started fresh:

| What they did | What changed |
|---|---|
| Planted a copy that nobody could check, with a list of their own choosing. The owner's next code took that list over. So it replaced a code that its device had never seen, or left out one that it should have replaced. | A new code takes only the name of a copy that its device couldn't check. |
| Gave two devices different keys, and changed the date beside a copy once. The two then undid each other's work at every look, for ever. | The service keeps one row for each key's signature, and a device touches only its own. |
| Made a new code on an iPhone while a Mac's code covered a key that the iPhone lacked. The screen said that the old code stops working. | The screen asks the service first. It says when the old code is still needed. |
| Let a sign-out fail, restarted Atrium, or let a sync overlap it. Atrium then took the owner's own sign-out for another device's, or the other way round. | The service remembers who removed the device, and tells it. Atrium no longer guesses. |
| Delivered a set-up that Atrium had given up on, while the owner tried the same code again. Atrium called the code wrong, and another code listed the same Mac twice. | A device can use its code again until it ends, and keeps its key until it's removed. |
| Sent a set-up with a wrong code and the passkey's public half. It made the service forget the code that had worked. | Only a good code changes anything. |
| Let the keychain fail as a code brought a key, then made a backup. That code opened nothing in it. | Nothing in Atrium. This ADR and the backup's spec had promised too much. It's in the limits below. |

Half of these came from the device guessing what the service had done. So the device now asks, and the part that guessed is gone. The reviewers' attacks from all five rounds then ran again on the new design, with thousands of random histories. Those found two more:

- **Atrium called a code done, though iCloud Keychain held a newer passkey.** The service now remembers when a device last asked to make one.
- **A code that had been replaced worked again.** A key came between a device's look and its new code, so the device could have checked a copy that it had only named. It now checks once more as it saves the new code.

**The sixth round,** by one more reviewer who started fresh:

| What they did | What changed |
|---|---|
| Opened Apple's sheet on two devices at once, each with a setup code. The service ended up with one passkey and iCloud Keychain with another. Atrium said that it had worked, and no other device could get in. | iCloud Keychain keeps every passkey, and the service says which one counts. |
| Had a key arrive on an iPhone after its last look, and restarted Atrium before the owner made a new code. A code that had long been replaced worked again. | A copy takes over the list of every copy that it replaces. |
| Made a new code on an iPhone that had one of its own, while only a Mac's code opened a second key. The screen said that the old code stops working. | The screen counts every copy that the service holds. |
| Planted 64 copies with the highest row numbers there are. Two devices then pushed each other's copy out at every look, for ever. | Chance decides which copies a flood pushes out, so both are soon back. |
| Signed in twice at once on one device. It was listed twice. | Both tries use the same key. |
| Set the date beside a copy to 1970 and spoiled its signature. The key that the owner's code brought from it then sealed what they typed. | Without a signature, the key counts as new on that device. |
| Used a setup code whose device had since been removed. Atrium called the code wrong. | Nothing in Atrium. The documents had promised too much. |
| Asked the service to remove 5,000 copies at once. The contract allows 64. | So does the service. |

Rounds three to five had each patched the first of these, on the premise that iCloud Keychain holds one passkey. That was so only because Atrium gave every passkey the same account. The rules about which passkey was made last are gone with it.

**The seventh round,** by a reviewer who saw only what the sixth had changed as new:

| What they did | What changed |
|---|---|
| Planted 60 copies before each of the owner's next two codes. Their names filled the list of a hundred, and a replaced code worked again on every device. | A new code names only copies that its device could check. |
| Held back the answer to an iPhone's first sign-in until that key had been removed and the iPhone was in again. The late answer brought the dead key back. Sync stopped, and the iPhone was listed twice. | An answer about a key from before changes nothing. |
| Set up a device as the first, though another had come before it. The new code's screen didn't say to keep the older code, which opened a key that was missing there. | Every new code's screen asks the service first. |
| Deleted the older passkeys, as this ADR had suggested. The third set-up had never arrived, so the one that counted was gone. | The advice. It now says to leave them. |

The first of these came from the same rule as one in round five: a new code also replaced copies that its device couldn't check. That rule gained nothing, so it's gone.

**The eighth round** had two reviewers who started fresh. The first took the login, the locked copies and the commands that put the service online. The login and the copies held. What they found was in the commands:

| What they did | What changed |
|---|---|
| Deployed from a terminal with `CI` set, as some editors do. Cloudflare's tool took over an address that was in use, without asking. | The command makes the tool ask. |
| Answered no when the tool asked whether to go on. The command then said that the service was online. | It reads the tool's own report of what went online. |
| Let anyone sign in, and set the service for another host. The check from outside found nothing wrong. | It tries every route, and the service says which host it was set for. |
| Changed the host, and let the new address fail. The new version was online by then, and refused every device at the old address. | Nothing, because the tool works in that order. The command says so, and what to do. |

The second took the screens, and how signing in fits with encryption:

| What they did | What changed |
|---|---|
| Lost the answer to whether another device came first, then pressed "No, this is my first". The device made a second key, which takes a new recovery code to cover. | It asks the service again before it makes a key. Without an answer it makes none, unless the owner goes back from waiting and says so again. |
| Opened Today's news about one new device while another signed in. Today never named the second. | A device's page counts only that device as seen. |
| Left a new device without its key for a day while a stranger signed in. The first list then counted the stranger as known. | It counts only the devices that were in before this one. |
| Let the database fail to open, then pressed "Try again". Everything worked but sync, until Atrium restarted. | Trying again starts sync too. |
| Opened the sign-in from Settings on a Mac without a key. The window behind asked whether this is the first device, which signing in would have answered. | The question waits until the sign-in is done. |

**Seven limits stay:**
- **Anyone can use up the free plan's 100,000 requests a day.** Sync then pauses until the next day. Nothing is lost.
- **Someone who can write to the service's database can hide or delete the locked copies.** Then the recovery code opens nothing on a new device until another device puts its copy back, within an hour of use. A backup file holds the copies too.
- **They can also put back an older copy** that one of the owner's devices signed. Its code then works on a new device until a device that knows better looks. If there's none left, it works until the owner makes another code. They still can't read anything.
- **They can delete a copy, or spoil its signature, before the owner's other devices learn what it had replaced.** One of those older codes can then work again, if a device still has its copy.
- **They can plant a copy that seems to hold another key.** Nobody can tell that it doesn't, so it stays, and the new code's screen says to keep the older codes too.
- **A backup made while a key is missing on that device** doesn't open with a code that covers only the missing key. Today says that a key is missing, and the same code brings it. The next backup then opens with that code too.
- **If a key and every code that covers it are lost for good,** the notice that a key is missing stays. What that key sealed is lost then, so the notice is true.

## Consequences
- **The login is ours to get right.** Each of its safeguards is taken out in turn by `make test-sync-breaks`, and a test must notice. A change to the login gets another independent review before it goes online.
- **The library [SimpleWebAuthn](https://simplewebauthn.dev) checks the passkey.** It's the service's first dependency, pinned by the lockfile.
- **Whoever holds the owner's Cloudflare login can make a setup code,** and so let a device in. That device still can't read anything without the owner's key. The Cloudflare account needs a strong second factor.
- **Whoever unlocks one of the owner's devices is in,** as with everything else on it.
- **Two things become public:** the host's name, because certificates are listed publicly, and the owner's Apple team ID, which Apple's passkey file names.
- **Revisit if** a device must get in without Apple's passkeys, such as a web page, or if signing slows down a sync on the iPhone.
