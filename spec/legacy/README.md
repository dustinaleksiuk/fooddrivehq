# Legacy model: the current Rails app

`rails_pickups.qnt` models the late-pickup behaviour of the Rails app (`../fooddrive`) as it is
today, in the new vocabulary (area = ward, staff = call-centre user). It is a frozen reference:
it documents the baseline the new spec (`../pickups.qnt`) was derived from, and reproduces the
bugs logged in `../fooddrive/KNOWN_BUGS.md`. Do not evolve it with the new system.

```bash
cd spec/legacy
quint test rails_pickups_test.qnt --main=rails_pickups_test
# Shows a counterexample (expected): stale edit page overwrites a driver's change
quint run rails_pickups.qnt --main=rails_pickups_small --max-samples=5000 --max-steps=30 --invariant noLostUpdates
```

## Source correspondence

| Spec | Rails |
|---|---|
| `isValid` | `app/models/pickup.rb` validations |
| `leastLoaded` / `assigneeChoices` | `User.find_next_active_call_centre_person` |
| `receiveCall`, `receiveText` | `TwilioController#after_recording_complete`, `#receive_text` |
| `staffCreate`, `openForm`, `saveForm`, `staffDelete` | `PickupsController`, `app/views/pickups/_form.html.erb` |
| `claim`, `unclaim` | `DriverPickupReservationsController` |
| `complete` | `DriverPickupCompletionsController` |
| `setEventStatus` | `EventsController#update` |
