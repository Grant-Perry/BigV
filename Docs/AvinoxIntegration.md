# Avinox motor data in BigVelo — feasibility

Researched 2026-11-26. Bike: Amflow PX Carbon. Nothing here has been tested on the bike yet.

## Verdict

| Goal | Possible? | Confidence |
|---|---|---|
| Motor data after the ride (power, torque, cadence, battery, assist mode, gear) | Yes, from the ride files on the display | Good. Community parsers agree; iPhone USB read reported once |
| Live motor data on the BigVelo cockpit | Not today. Needs our own reverse engineering of the bike's Bluetooth link, which may fail | Unknown |
| BigVelo sends Apple Watch heart rate to the bike | Plausible, standard Bluetooth profile | Untested |
| Official SDK, API or broadcast to bike computers | None found | |

## 1. What Avinox offers officially

- Manual v2.0 (2026-11): Avinox Ride pairs over Bluetooth. Accessories are things the bike receives (heart rate over ANT+ or Bluetooth, wireless controller). It describes no data broadcast or file export.
- Release notes, 2026-11-17 (display v01.03.03.50 / DP200 v04.05.06.50, app 1.4.6): Apple Watch connectivity for bike status, unlock, heart rate and ride data, **DP200 display only**. Amflow lists a 2-inch OLED display for the PX Carbon without a model code; it is probably not a DP200.
- Apple Health: a news article (Brújula Bike, 2026-11-20) says route data syncs to Health with the Apple Watch feature. No official page read says so.
- Third-party sync: Strava. Forum users report rider and motor power in Strava's "original" FIT; another developer's notes say motor power there is unproven. Strava's API has no documented original-file download.
- EU Data Act: data requests by email (support@avinox-ebike.com), delivered as txt/csv. No API.
- Bike computers: forum users and community notes report no e-bike data over ANT+ (no LEV profile) or Bluetooth. A tuning-chip seller claims otherwise; low weight.

## 2. Path A — import the display's ride files (recommended)

The display mounts as a USB mass-storage drive (reported: FAT32, about 60 GB, VID 0x2CA3 / PID 0x0020). One developer with an Amflow and an iPhone reports that plugging the display into the iPhone works. Another tool says an adapter or a USB-A to USB-C cable may be needed.

Files: `ride_rec/ride_rec_<id>.proto` and `ride_rec/<account-id>/ride_rec_<id>.proto`. The Avinox Ride app keeps its own copies as `cloud_ride_rec_*.proto` (readable on Android; unconfirmed in the iPhone Files app).

### Format (community reverse engineering, not documented by DJI)

Little-endian. Magic `0xA5A5A5A5` at offset 0. Byte 4 = header version: 8 → 251-byte header, 6 → 163.

| Header offset | Content |
|---|---|
| 6 | ride id, uint32 |
| 10 / 14 | start / end, uint32 unix seconds |
| 18 | distance m, uint32 |
| 22 / 26 | ascent / descent, float32 |
| 110–127 | bike serial, ASCII (private: do not store) |
| 128 | account id (private: do not store) |
| 245 | sample count (v8; can be off by one, read to end of file) |

Rides recorded before app pairing carry seconds-since-boot instead of wall-clock time.

Frames: `uint16 type` (low byte `0xEB`), `uint16 length`, protobuf payload, 2-byte checksum (not needed to read). About one sample per second.

| Field | Channel | Scale |
|---|---|---|
| 7 | speed km/h | ÷100 |
| 8 | assist mode (0 off, 1 Eco, 2 Trail, 3 Turbo?, 4 Auto, 5 Boost, 20+ custom) | raw |
| 9 | cadence rpm | ÷100 |
| 10 / 11 / 12 | motor / rider / total torque Nm | ÷100 |
| 13 / 14 / 15 | rider / motor / total power W | ÷100 |
| 22 | gear | raw |
| 23 | ride distance m | raw |
| 31 / 32 | latitude / longitude | float64 |
| 39 / 40 | altitude m / gradient % | signed ÷100 |
| 41 | temperature °C (-99900 = none) | signed ÷100 |
| 42 | air pressure kPa | ÷100 |
| 51 | heart rate | raw |
| 52 | energy so far (sources disagree: J or kcal×1000) | verify |
| 71 | battery % | raw |
| 72 | timestamp, unix seconds | raw |
| 73 | odometer m | raw |
| 75 | event (2 = last sample) | raw |

An omitted field means zero for speed, power, torque and assist, and unknown for altitude, position, temperature, pressure and heart rate.

`buried_rec/buried_file_cur.json` also holds per-session battery detail (cell voltages, temperatures, current) and time per assist mode and gear.

### BigVelo work

1. `AvinoxRideParser` (pure Swift, no dependency) plus tests against a real file. Port from lucad87's MIT parser with attribution. Do not copy ManuelW77's GPL code.
2. Folder or file import with `fileImporter`; read-only. Remembering the external folder between plug-ins needs testing.
3. Match to a BigVelo ride by time overlap; correct clock offset against GPS if needed.
4. `RideSample.power` and `.cadence` already exist and are unfilled. New schema version (V5) adds motor power, torques, assist mode, gear, battery, temperature. Backup payload needs the same fields.
5. Ride detail: rider vs motor power chart, battery against distance and climbing, time per assist mode, battery used per climb and lap.
6. Apple Health: add cycling power (rider only) and cadence to the workout export.
7. Later: battery-per-km history feeding a range check on planned routes.

## 3. Path B — live data (research gate first)

No published service UUIDs, protocol or decoder. One GitHub comment says the BikeBridge team captured Avinox Bluetooth traffic and partly implemented it; their repository shows nothing about Avinox.

Test, in order, stopping at the first failure:

1. Scan the powered display with nRF Connect or LightBlue; record advertised name and services. Look for standard ones (Cycling Power 0x1818, Speed/Cadence 0x1816, Battery 0x180F).
2. Install Apple's Bluetooth logging profile, capture Avinox Ride talking to the bike with PacketLogger (Additional Tools for Xcode).
3. Record that same ride, copy its `.proto`, and search the packets for matching speed, cadence and battery values. High-entropy payloads mean encryption: stop.
4. Check whether a second app on the same iPhone receives the notifications. iOS shares one link between apps, but delivery to both and any per-session authentication are unverified here.

Constraints even on success: read only, never send commands; a firmware update can break it; check Avinox's terms before shipping; capture files contain account and bike identifiers, so keep them out of git.

Live alternative without Avinox: power-meter pedals give rider power and cadence over the standard Bluetooth profile. No motor or battery data.

## 4. Path C — heart rate to the bike

BigVelo already receives Apple Watch heart rate. The iPhone could advertise the standard Heart Rate service (0x180D) so the display pairs it as a monitor, enabling Smart Heart Rate Control without a chest strap.

Risks: background advertising is limited on iOS; the display may refuse an iPhone it is already linked to through Avinox Ride; only one heart rate accessory at a time. Because heart rate changes motor assistance, BigVelo must stop sending when the Watch reading goes stale.

## Do not

- Use cloud-import tools that take the Avinox password (credentials pass through a third party's server).
- Write to or delete from the display drive.

## Open items to test on the bike

1. Plug the display into the iPhone: does a drive appear in Files, and which cable works?
2. Which display model and firmware is fitted?
3. One real ride file to validate the parser (field 52, header version).

## Sources

- [User manual v2.0](https://manuals.avinox-ebike.com/acd22432476047d792bac4d6a1aaea54/UM/20261117/Avinox_Drive_System_User_Manual_en.pdf)
- [Release notes 2026-11-17](https://manuals.avinox-ebike.com/acd22432476047d792bac4d6a1aaea54/RN/20261117/Avinox_Release_Notes_en.pdf)
- [ManuelW77/avinox-ridedata-server notes](https://github.com/ManuelW77/avinox-ridedata-server/blob/main/ERKENNTNISSE.md) (GPL-3.0)
- [lucad87/avinox-setup-app](https://github.com/lucad87/avinox-setup-app) (MIT)
- [Avinox Ride Explorer](https://avinox-beta.avinoxride.workers.dev/) (parser source read; license not checked)
- [sgmess/avinox](https://github.com/sgmess/avinox)
- [Privacy review of the Android app](https://github.com/chaffed/avinox-ride-privacy-review) and [BLE issue](https://github.com/chaffed/avinox-ride-privacy-review/issues/1)
- [BikeBridge](https://codeberg.org/bg443/BikeBridge)
- [Amflow PX Carbon specs](https://www.amflowbikes.com/px-carbon/specs)
- [Brújula Bike on the November update](https://en.brujulabike.com/avinox-rolls-out-an-update-adding-automatic-shifting-apple-watch-support-and-a-new-anti-theft-system-to-its-motors/)
- [Forum: ANT+ support](https://www.emtbforums.com/threads/dji-avinox-ant-support-%E2%80%93-does-it-transmit-e-bike-data-to-garmin-devices.46377/), [merging FIT files](https://www.emtbforums.com/threads/merging-avinox-fit-file-power-data-with-garmin-gps-hr-data.48461/)
- [Avinox EU Data Act page](https://www.avinox-ebike.com/terms/eu-data-act)
