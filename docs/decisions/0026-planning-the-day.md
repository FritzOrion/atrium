# 0026: How a day's plan is kept

- **Status:** Accepted as part of the planning plan. The rules and the data are built. The screens come next.
- **Date:** 2026-12-31
- **Deciders:** owner, Claude
- **Builds on:** [0024](0024-sync-through-cloudflare-d1.md), which decides every conflict field by field, and [0017](0017-encrypting-synced-data.md), which seals each field.

## Context
Planning the day is the first part of Atrium that holds the owner's own words. The owner approved [the mockup](../design/planning-mockup.html) and its rules: up to three goals, a timeline, things that repeat, a plan in the morning and a short wrap-up in the evening.

The same day will be planned on several devices, which may be offline. Three things could go wrong:
- something typed disappears
- something ticked comes back
- something that repeats shows twice, or piles up

## Options
**When something is for**

| | For | Against |
|---|---|---|
| A day and a time in two fields | Simple to ask for | Conflicts are decided per field. One device says "tomorrow", the other "3 PM", and the result is "tomorrow at 3 PM", which nobody chose. |
| **One field for both** | The result is always something the owner chose | It has to be read before it can be compared |

**What happens when a day ends**

| | For | Against |
|---|---|---|
| A job moves what's left to the next day | The stored day is always right | It has to run on time, and two devices would both do it |
| **Nothing happens, and an open task from before shows today** | Nothing can be missed or done twice | "Moved 3 times" has to be worked out |

**The days of something that repeats**

| | For | Against |
|---|---|---|
| Write each day ahead | Each is a task like any other | Days pile up, and two devices write the same one twice |
| One row that moves to its next day | Small | No history, and two devices that tick it skip a day |
| **Work days out from the rule, and write one when the owner does something with it** | Nothing piles up | Two devices can write the same day, so they must write the same row |

## Decision
**Two synced tables, `tasks` and `repeats`. A task's row holds only what the owner decided, and everything else is worked out from the clock.**

### Tasks
- **"When" is one text:** nothing for later, `2027-03-04`, `2027-03-04T15:00`, or `skipped`. It's the time on the wall, so 3 PM stays 3 PM on a trip.
- **The day changes when Atrium's morning starts,** at 5 AM. What's ticked after midnight still belongs to the evening before.
- **A goal names its day and its place,** as in `2027-03-04 1`. So goals end by themselves. Moving a task to another day takes its goal away.
- **Three goals is a rule of the screen.** Two devices can pick more while they're apart. Today then shows the first three, and the others stay in the day.
- **"Moved 3 times" comes from the first day it was planned for.** A counter would count an evening twice when two devices wrap it up.
- **Letting go is the trash** of ADR 0024, so it can be undone until the owner erases it by name.

### Repeating things
- **A day's ID is worked out** from the repeating thing's ID, the day, and a seed that's sealed like any other value (`WorkedOutID`). So every device makes the same row, and the sync service can't tell which day it's for.
- **A day is written as if in 1970** (`SealedMirror.addWorkedOut`), and what the owner did with it follows as an edit. Adding a row dates all of its fields. Without this, a device that gives Tuesday a time would undo the tick from one it hadn't heard of.
- **Equal values get equal edit times.** The random digits of these times come from the value and the owner's key. So two devices that write the same day have nothing to settle, and a day that one erased isn't brought back by the other.
- **A day names what it's a day of, which day it is, and the title it had.** The thing it belongs to can be erased, or arrive later. The day then still has its title, and still counts as one of its days. All three are sealed, so the service can't read the link.
- **Only one open day shows,** the one that's planned last. So a missed Tuesday waits until it's done or the next one is due. Once the owner has done anything with a later day, the earlier ones don't come back by themselves. That also holds after a stop.
- **A day that the owner moves past the next one shows on its new day.** If Wednesday's is moved to Saturday at 6 PM, it's there on Saturday, also if Friday's isn't done. Friday's shows after it. If a day is moved onto the next one's own day, the next one shows, and doing that counts for both.
- **An earlier day that the owner brings back shows** until the next one is due. Its row then names no day, because it's no longer one of a series to them.
- **Two rows can hold the same day,** when a task starts to repeat on a day that another device has already written. Once one of them is ticked or skipped, the day is done.
- **Its days are dates on the calendar.** "Every Monday at 4 AM" is Monday's 4 AM, which the owner sees at the end of their Sunday. So if something "every day at 1 AM" is done, and its time then becomes 11 PM, that date is done already. It shows again the next day.
- **What repeats keeps its ID for good.** The ID is worked out from the task that it started as. So two devices that make the same task repeat make one thing, by the rule that was chosen last. Starting it again after a stop, or after erasing it, brings back the same one. A new ID each time made twins, in the first two reviews.
- **What the owner chooses when they start something is dated now,** not in 1970: its rule, its time, and that it isn't stopped. Otherwise an older start and stop on a device that this one hasn't heard from would win. Only its title and seed are worked out. Something that they erased and start again is dated now as a whole, because another device may still hold all of it.
- **While it waits to be opened, it can't start again** (`NotOpenedYetError`). This device can't see yet what it would change.

### What Atrium does by itself
- **As little as possible.** What the owner chose nothing for in the wrap-up stays as it is, because an open task shows the next day anyway. An earlier version wrote "tomorrow" for it. That could bring back what another device had erased, and end a goal that it had ticked.
- **The one exception is skipping.** When a rule changes or ends, the open days that had made way are skipped, or they'd come back. That gives way to anything that the owner did, also on a device that this one hasn't heard from (`SealedMirror.givingWay`). Its edit time comes right after the value it replaces, with the lowest digits. So the owner's own edit is always the later one, also on a clock that's behind.

### Old screens
A screen can show something that another device has changed since.
- **A change goes to what the database holds now,** and writes only the fields that differ.
- **The wrap-up passes over what was done, moved or let go of since.**
- **Putting back acts only on what's still let go of.** A day that's still to come stays. Otherwise it's for today, and a tick from an earlier day goes.

### Kept texts
Two devices can type the same text into the same field. One of the two edits loses, though nothing is lost. So a text that its item still holds is no longer listed as a kept text. A title that Atrium worked out isn't listed either, because the owner never typed it.

### Reading what the owner types
Plain rules read days and times, such as "every Tuesday at 9am" (`Reading`). No AI takes part, so the same words always mean the same.
- **They read all of it or none of it.** What they aren't sure of stays in the title, such as "every other Monday", "at two or three" and "Monday and Wednesday". A part of those would say something else than the whole.
- **They check what's left.** If words that say when are still beside what was read, as in "every March 5" or "in two months at 3pm", nothing is read. If only a time was read, they may not be anywhere. So a word that they don't know between two days, as in "Monday thru Friday", can't turn two days into one.
- **They know a word or they don't,** and a word that they don't know can still be about when. Usual short forms ("tmrw", "2 wks") are read, and a day that's one letter off ("Tusday") stops the reading. Something that no list has, as in "dentist in the new year at 3pm", is for today at 3 PM, with its words in the title.
- **An end stays in the title.** "Take a pill every day until Friday" repeats every day, as "Take a pill until Friday", and the owner stops it. Atrium has nowhere else to keep an end, and for today alone, tomorrow's pill would be missed. With an exception or a start that they can't read, as in "every day except Friday" or "every Monday from April", nothing is read.
- **A text that isn't read is for today,** with every word in its title. So a wrong day is the worst mistake, and a day that isn't read is a small one. The screen shows what was understood before the owner adds it.
- **A day with a name is that date,** also in its early hours. "March 12 at 2am" is on March 12. "Tonight at 2" and "Friday at midnight" come after that day's evening.
- **A time that has passed is tomorrow's,** unless the text says today.

## Result
Tried against the real sync service on a Mac. The Mac ticks a repeating thing, and an hour later the iPhone gives the same day a time. Neither has heard from the other.

| How the day is written | After a sync |
|---|---|
| As any new row | The tick is lost, and the title shows up as a kept text |
| As if in 1970, with a copy of the title | Both edits stay, but the title still shows up as a kept text |
| **As if in 1970, without a title** | **Both edits stay, and nothing else shows up** |

Since then, a day also holds the repeating thing's title, in a field that isn't one of the owner's texts.

Random histories now plan, tick, move, repeat, wrap up and erase on three devices that go offline, and compare the devices afterwards (`PlannerHistoryTests`, part of `make test-sync`). After each step, no screen may show a repeating thing twice or a task without a title, or hide one that isn't done.

An independent review then tried to break the first version, and the histories became stricter. Together they led to most of the rules about repeating things and old screens above. Before that:
- a task that two devices made repeat showed twice
- a day that was erased could return, and one could be left without a title
- after a stop, earlier open days came back one by one
- an old screen could undo a newer plan
- an early flight was read as a day late

A second review of the corrected version found seven more problems. Six are fixed, and led to the rules about IDs, about what Atrium does by itself, about days that are brought back or stored twice, and about reading all or nothing. The seventh is under Consequences. Before that:
- something erased and started again showed twice
- a day that one device moved ahead was skipped by the other
- an earlier day that the owner brought to today was on no list
- a tick came back when two rows held the same day
- "Gym Monday, Wednesday and Friday" became Monday's

A third review found that something erased and started again could stop by itself, that the wrap-up's own moves did harm, and eight more kinds of texts with a wrong day, such as "Dentist on Friday 12th". Since then, a test builds thousands of texts from parts whose meaning is known, such as "on Friday the 12th" and "every other Friday", in every order. Each must be planned for just that, or stay as it is (`ReadingMeaningTests`).

A short fourth review of those corrections found three more things, which are fixed too:
- something that one device started could be stopped by an older stop on another that it had never heard of
- a day that was moved past the next one was hidden on its new day
- words that the rules didn't know, such as "&", "thru", "tmrw" and "twelfth", still led to a wrong day

It also found that the random histories couldn't have noticed the first two. They now start what another device has stopped, and check that each hidden day has a reason and that what repeats is as the owner last chose.

## Consequences
- **The worked-out IDs, seeds and edit times are frozen once real plans exist** ([spec](../privacy/encryption-format.md#shared-codes)). A change would make days that are done due again. Their known answers come from a separate program (`scripts/planning-reference.py`).
- **The sync service can tell a day of something that repeats from other tasks,** by its edit times. It can't tell which day it is, or of what.
- **A new content key must not change what's worked out.** The seed stays with the repeating thing, so its days keep their IDs. But two devices that seal with different keys would make the same task repeat as two things. If Atrium ever makes new keys, it has to settle that first.
- **Some conflicts have no right answer.** All devices then agree on one, and no text is lost:
  - If the time of a repeating thing changes on one device, and another writes today's with the old time meanwhile, today's has one of the two.
  - Choosing what's already chosen is no edit. If one device starts something again by its old rule, and another gave it a new rule meanwhile, the new rule stays.
  - If one device erases a task for good and another moves it meanwhile, it returns as the second one had it. A tick that only the first had seen is gone. That's the rule of ADR 0024.
  - In the same way, a task can return beside what repeats. One device makes it repeat and then erases that day for good. Another, which has heard of neither, moves the task. It returns as an ordinary task, and the owner deletes it once more.
  - An erased day of something that repeats can return too. One device gives the thing a new time and then erases today's for good. Another, which has heard of neither, writes today's with the old time. The erase never saw that value, so the day returns. Preventing this would change the rules of sync, in the service and on every device.
- **Revisit** if the owner wants projects, or something that repeats a number of days after it's done. The first needs another table. The second can't be worked out from a rule alone.
