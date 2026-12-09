# Microsoft Store submission API client

`ms-store-submission-client` is the Node.js tool that puts Vesopa's Windows apps
on the Microsoft Store through Partner Center's submission API: it stages a
submission (package, release notes, listing), uploads the `.msix`, commits it
for certification and reports what the Store serves. Developers and the GitHub
Actions workflow **Windows - till release** use it; nobody else does. It runs
on the owner's PC or a GitHub runner (Node 18 or newer), never on a server.
Package version 1.0.0 (`package.json`, private, ES modules). It manages five
Store apps (`src/apps.config.js`):

| Key | App | Store ID |
|---|---|---|
| `vesopa-epos` | Vesopa EPOS (till) | 9PDMNJXNFZCW |
| `vesopa-kitchen` | Vesopa Kitchen | 9P29NN3R5PGS |
| `vesopa-display` | Vesopa Customer Display | 9P8JCLQ5M3SQ |
| `vesopa-express` | Vesopa Express (kiosk), reserved 2026-09-11 | 9N5W5VLP2948 |
| `vesopa-loyalty` | Vesopa Loyalty (installs as "The Vesopa Kitchen" demo), reserved 2026-09-13 | 9N6VWPJ25VPH |

## How it fits with the other Vesopa apps

- The packages come from the Flutter apps: `vesopa_epos`, `vesopa_epos_kitchen`,
  `vesopa_epos_display`, `vesopa_express`, `vesopa_loyalty`
  (`dart run msix:create`, Store identity `CN=3AD172E6-...`).
- The release notes come from `vesopa_epos/docs/store-listing-<version>.md`
  and are written here as `notes-<msix version>-<app>.txt`.
- [`.github/workflows/windows-till-release.yml`](../.github/workflows/windows-till-release.yml)
  (input `store`) runs `npm ci`, `examples/cancel-pending.js`,
  `examples/stage.js vesopa-epos <msix> notes-<version>-epos.txt` and
  `examples/commit.js vesopa-epos`.
- The older one-off release scripts in `tool/release_*.py` (for example
  `tool/release_store_2026_11_16.py`, `tool/release_store_updates.py`,
  `tool/publish_memberships.py`) call `stage.js` and `commit.js` from here.
  The four `release_store_2026_11_*.py` scripts still name the old path `C:\Users\azureuser\develop\Vesopa-Ltd`.
- The unsigned installers on admin.vesopa.com/downloads do not use this
  client (`tool/build-installers.ps1`).

## APIs and connections

| Connection | Host | Direction | Authentication | Where in the code |
|---|---|---|---|---|
| Azure AD / Microsoft Entra token (client credentials) | `https://login.microsoftonline.com/<tenant>/oauth2/token` | client to Microsoft | `MS_STORE_TENANT_ID`, `MS_STORE_CLIENT_ID`, `MS_STORE_CLIENT_SECRET` (from `.env`, or GitHub secrets in the workflow) | `src/auth.js` |
| Microsoft Store submission API (Partner Center) | `https://manage.devcenter.microsoft.com/v1.0/my/applications/...` | client to Microsoft | bearer token from the step above; the Entra app needs the Manager role in Partner Center | `src/client.js` |
| Package upload | Azure blob SAS URL returned as `fileUploadUrl` | client to Microsoft storage | the SAS URL itself | `src/client.js` `zipAndUploadFiles` |

Store IDs can be overridden with `VESOPA_EPOS_STORE_ID`,
`VESOPA_KITCHEN_STORE_ID`, `VESOPA_DISPLAY_STORE_ID`, `VESOPA_EXPRESS_STORE_ID`,
`VESOPA_LOYALTY_STORE_ID`. Other switches: `STAGE_VERSION`, `PUBLISH_MODE`
(`Immediate`, else Manual), `CERT_NOTES_REPLACE`. In the workflow the secrets
can also come from `MICROSOFT_TENANT_ID`/`AZURE_TENANT_ID`,
`MICROSOFT_VESOPA_CLIENT_ID`/`MICROSOFT_APPLICATION_ID`/`AZURE_CLIENT_ID` and
`MICROSOFT_VESOPA_CLIENT_KEY`/`MICROSOFT_VESOPA_CLIENT_SECRET`/`AZURE_CLIENT_SECRET`
(`tool/ci_pick_secrets.sh`, `tool/ci_use_pair.sh`).

## Structure

```
ms-store-submission-client/
  package.json, package-lock.json   dependencies: archiver 8, dotenv
  .env.example                 the variables to fill in; copy to .env
  .env                         the real credentials (gitignored, on this PC only)
  src/
    auth.js                    Entra client-credentials token, cached
    client.js                  StoreSubmissionClient: list/get apps, create/get/update/commit/delete submission, status, waitForStatus, zipAndUploadFiles
    apps.config.js             app keys and Store IDs; resolveStoreId()
    cli.js                     small CLI: list-apps, get-app, create-submission, status, commit, delete-submission
    release-notes.js           checks a release note's shape (one paragraph per line)
  examples/
    stage.js                   stage a submission: package + notes, never commits
    commit.js                  commit a staged submission (THIS ONE SHIPS) and watch it
    set-notes.js               replace release notes on a staged submission
    set-cert-notes.js          set the notes for certification on a draft
    set-listing.js             fill a submission's listing from a JSON file in listings/
    preflight.js               check everything lines up before submitting
    whats-published.js         what the Store serves against what the code says
    cancel-pending.js          cancel a submission in certification or waiting (owner, 2026-10-09)
    delete-draft.js            delete a draft this client staged
    flights.js                 package flights (private releases to named testers)
    list-apps.js, get-token.mjs   read-only checks
    create-submission.js       the original full example (commit commented out)
  listings/                    express-1.0.0.0.json, express-eula.txt, loyalty-1.0.0.0.json: first submissions typed by hand
  verify-listing.mjs           prints the loyalty app's pending submission listing and errors
  notes-<version>-<app>.txt    release notes per version (131 files; .gitignore says generated, but most are committed)
  _VesopaEPOS(Microsoft Graph format).json   the Entra app manifest of "VesopaEPOS" (no secret values in it)
  node_modules/                generated by npm
```

## Build, run, test

```bash
cd ms-store-submission-client
npm ci                                   # use ci: a plain install once left archiver 7 (see What's left)
node src/cli.js list-apps                # read-only: proves the credentials
node examples/preflight.js vesopa-epos
STAGE_VERSION=1.16.63.0 node examples/stage.js vesopa-epos ../vesopa_epos/build/store/vesopa-epos-store.msix notes-1.16.63.0-epos.txt
node examples/commit.js vesopa-epos      # sends it to certification
node examples/whats-published.js
```

There are no automated tests in this folder. On GitHub: Actions >
**Windows - till release** with `store` on. See also [RELEASING.md](../RELEASING.md)
section 2.

## Status

- Working through the API from September 2026 until 2026-11-18 (till 1.16.55).
  Every till release from 1.16.56 (2026-11-20) to 1.16.63 (2026-12-04) went to
  admin.vesopa.com/downloads only; the Store upload failed for want of a working
  client secret (docs/OWNER-REQUESTS.md).
- 2026-11-27: the Store zip fixed for archiver 8 (#97).
- 2026-12-03: `npm ci` fixed "does not provide an export named 'ZipArchive'"
  (archiver 7.0.1 installed where the lockfile wants 8.0.0).
- 2026-12-04: `vesopa_epos/build/store/vesopa-epos-store.msix` 1.16.63.0 built on
  this PC for the owner to upload by hand in Partner Center.
- 2026-12-07: dependency bump (minimatch 11.0.11).

## What's left

- [ ] API sign-in is blocked: the Entra app "Vesopa" (client 335a71ee...) is set to Microsoft Account users only (AADSTS9002346). The owner sets Supported account types back to this organisation's directory, or registers a separate Store app. Source: docs/OWNER-REQUESTS.md, 2026-11-30 and 2026-12-03. Waits on: owner (Microsoft Entra).
- [ ] Make a new client secret for the Store submission app (VesopaEPOS) in Entra (App registrations > Certificates & secrets) and save it in GitHub as `MS_STORE_CLIENT_ID` and `MS_STORE_CLIENT_SECRET`, then re-run Windows - till release with store only. The old secret `MICROSOFT_VESOPA_CLIENT_KEY` is refused as invalid. Source: docs/OWNER-REQUESTS.md, 2026-11-20 and 2026-11-23. Waits on: owner.
- [ ] Upload till 1.16.63.0 (`vesopa_epos/build/store/vesopa-epos-store.msix`) by hand in Partner Center, since the API cannot. Source: docs/OWNER-REQUESTS.md, 2026-12-04. Waits on: owner.
- [ ] Store state of Vesopa Loyalty 1.0.14.0 and Express 1.0.16.0 (staged 2026-10-20 by `tool/release_express_loyalty_2026_10_20.py`) not checked here. Run `node examples/whats-published.js` once the API works. Waits on: owner (credentials), then code.
- [ ] Old paths: `tool/release_store_2026_11_05.py`, `_11_12`, `_11_15` and `_11_16` name this folder as `C:\Users\azureuser\develop\Vesopa-Ltd\ms-store-submission-client`; the PC is now `C:\Users\Pontardawe\develop\Vesopa-Ltd`. Fix before using one of them again. Source: checked 2026-12-08. Waits on: code.
- [ ] Two notes in the handover text below disagree: one says Vesopa's submissions are `Immediate`; the later one says every submission has been `Manual` since September 2026 (stage.js sets Manual unless `PUBLISH_MODE=Immediate`). The code agrees with Manual. Waits on: nothing (documentation).
- [ ] The handover text below says "three apps" in places; the client now manages five (Express and Loyalty added in September 2026).

## Handover notes

The sections from here to the end are the original handover of this folder.

A small, reusable Node.js client for the Microsoft Store submission API
(Partner Center), set up for **Vesopa EPOS**, **Vesopa Display**, and
**Vesopa Kitchen**. It wraps the REST calls to create/update/upload/commit
app submissions instead of doing everything by hand in Partner Center.

## Does this cost anything?

No. Confirmed against Microsoft's docs:

- The submission API itself is free to call — it's included with the
  Partner Center developer account you already have (the one-time
  developer account registration fee, which you've already paid since
  your apps are live).
- The Azure AD app registration needed to authenticate is free.
- Creating an Azure AD directory, if you don't already have one, is also
  free — Partner Center lets you create one at no charge.

The only thing that ever changes state in the real world is calling
`commitSubmission(...)`, which sends a submission to Microsoft's
certification pipeline. That's not a money cost, but it is a real action —
see "Safety notes" below.

## One-time setup (you need to do this yourself — it requires your own
Partner Center / Azure AD login)

1. **Azure AD directory.** If your Partner Center account isn't already
   linked to an Azure AD directory, create one (Partner Center prompts you
   for this, or see
   [Create a new Azure AD tenant](https://learn.microsoft.com/en-us/windows/apps/publish/partner-center/create-new-azure-ad-tenant)).
2. **Associate Azure AD with Partner Center**, if not already done: see
   [Associate your Partner Center account with Azure AD](https://learn.microsoft.com/en-us/windows/apps/publish/partner-center/associate-azure-ad-with-partner-center).
3. **Add an Azure AD application** from Partner Center: **Account
   settings > Users > Azure AD applications > Add Azure AD application**.
   See [Manage Azure AD applications in Partner Center](https://learn.microsoft.com/en-us/windows/apps/publish/partner-center/manage-azure-ad-applications-in-partner-center).
4. Assign that application the **Manager** role on your Partner Center
   account.
5. Copy the **Tenant ID** and **Client ID** shown for the app.
6. Generate a **Key** (client secret) for the app and copy it immediately
   — Partner Center only shows it once.
7. Copy `.env.example` to `.env` and fill in `MS_STORE_TENANT_ID`,
   `MS_STORE_CLIENT_ID`, `MS_STORE_CLIENT_SECRET`. Never commit `.env`
   (it's already in `.gitignore`).
8. Fill in `VESOPA_DISPLAY_STORE_ID` in `.env` once you have that app's
   Store ID from **Partner Center > App identity**. Vesopa EPOS
   (`9PDMNJXNFZCW`) and Vesopa Kitchen (`9P29NN3R5PGS`) are already filled
   in.

Note: the API can only manage submissions for apps that **already exist**
in Partner Center and already have at least one completed submission
(including the age ratings questionnaire) done manually. It can't create a
brand-new app from scratch — that first submission has to happen in the
Partner Center UI.

## Install

```bash
npm install
```

## Use it as a library

```js
import { StoreSubmissionClient } from "./src/client.js";
import { resolveStoreId } from "./src/apps.config.js";

const client = new StoreSubmissionClient({
  tenantId: process.env.MS_STORE_TENANT_ID,
  clientId: process.env.MS_STORE_CLIENT_ID,
  clientSecret: process.env.MS_STORE_CLIENT_SECRET,
});

const storeId = resolveStoreId("vesopa-kitchen"); // or "vesopa-epos" / "vesopa-display"

const apps = await client.listApplications();
const submission = await client.createSubmission(storeId);
// ...edit submission fields, then:
await client.updateSubmission(storeId, submission.id, submission);
await client.zipAndUploadFiles(submission.fileUploadUrl, ["./MyApp.appx"], "./out.zip");
await client.commitSubmission(storeId, submission.id);
const finalStatus = await client.waitForStatus(storeId, submission.id);
```

See `src/client.js` for the full method list: `listApplications`,
`getApplication`, `createSubmission`, `getSubmission`, `updateSubmission`,
`commitSubmission`, `getSubmissionStatus`, `deleteSubmission`,
`waitForStatus`, `zipAndUploadFiles`.

## Use the CLI

```bash
node src/cli.js list-apps
node src/cli.js get-app vesopa-epos
node src/cli.js create-submission vesopa-kitchen
node src/cli.js status vesopa-kitchen <submissionId>
node src/cli.js commit vesopa-kitchen <submissionId>
node src/cli.js delete-submission vesopa-kitchen <submissionId>
```

## Full example (create → upload → stop before commit)

```bash
node examples/create-submission.js vesopa-kitchen ./path/to/package.appx
```

This creates a real in-progress submission, uploads your package, and then
stops — the `commitSubmission` call is commented out so nothing ships to
Microsoft's certification queue until you uncomment it deliberately.

## Releasing a Vesopa version, end to end

This is the path that was actually used for 1.6.7.0, in order. Everything
before `commit.js` is reversible; that one is not.

```bash
# 0. Build the packages first. All three apps must have the same version in
#    pubspec.yaml (`version:` AND `msix_config.msix_version`), and the Store
#    refuses a version it has already accepted.
(cd ../vesopa_epos        && flutter build windows --release && dart run msix:create --store)
(cd ../vesopa_epos_kitchen && flutter build windows --release && dart run msix:create --store)
(cd ../vesopa_epos_display && flutter build windows --release && dart run msix:create --store)

# 1. Prove the credentials work. Read-only, changes nothing.
node src/cli.js list-apps

# 2. Stage: create the draft, attach the package, set the notes, upload.
STAGE_VERSION=1.6.8.0 node examples/stage.js vesopa-epos     ../vesopa_epos/build/store/vesopa-epos-store.msix notes-1.6.8.0-epos.txt

# 3. Fix the wording without re-uploading tens of megabytes, as often as needed.
node examples/set-notes.js vesopa-epos notes-1.6.8.0-epos.txt

# 4. Ship it. Unpacks, validates, and goes to certification.
node examples/commit.js vesopa-epos
```

### Nothing reaches a till until you press Publish now

From September 2026 every submission is staged with `targetPublishMode:
Manual` (`PUBLISH_MODE=Immediate` for the rare fix that must go out the moment
it is certified). The venue asked for exactly this: "updates should require
manual approval, so we can test first". So the order is:

1. `commit.js` -- Microsoft certifies it (hours to a day or two).
2. It then sits in Partner Center as **ready to publish**. No till can see it.
3. Install it on the office till and test it (the Store's own "Get updates" on
   a till in the test flight, or the same version built locally and sideloaded).
4. Press **Publish now** in Partner Center. Only then do tills update.

A venue that wants each till to wait for a person as well runs
`vesopa_epos/tool/till-updates.ps1 off` on it: the Store then stops installing
updates by itself, and the till's About page offers "Check for updates".


Package paths differ per app, because the kitchen's msix config has no
`output_path`:

| App | Key | Store ID | Package |
|---|---|---|---|
| Vesopa EPOS | `vesopa-epos` | 9PDMNJXNFZCW | `vesopa_epos/build/store/vesopa-epos-store.msix` |
| Vesopa Kitchen | `vesopa-kitchen` | 9P29NN3R5PGS | `vesopa_epos_kitchen/build/windows/x64/runner/Release/vesopa_epos_kitchen.msix` |
| Vesopa Customer Display | `vesopa-display` | 9P8JCLQ5M3SQ | `vesopa_epos_display/build/store/vesopa-display-store.msix` |

### There is no "validated but not submitted" state

Say this out loud before starting, because Partner Center's UI implies
otherwise and it caused a whole round of confusion on 1.6.7.0.

Uploading a package puts a zip in blob storage and nothing else. **The Store
does not open that zip until the submission is committed**, and the same
commit carries the submission straight into certification. Until then Partner
Center shows *Packages: Unchanged* with the previous package still listed as
Validated, and the API shows the new one with no version, no languages and no
capabilities. None of that means the upload failed — check it by reading the
blob back, which `stage.js` does and prints.

If somebody wants to see a validated package and press **Submit** themselves,
the msix has to be dragged into Partner Center by hand. This API cannot offer
that; do not promise it.

Check `targetPublishMode` too. Vesopa's submissions are `Immediate`, so
anything that passes certification goes live to every venue with no second
gate.

### Release notes: the format

From 1.6.7.0 onwards, every Vesopa release note is:

```
Version 1.6.7.0 - Short title of the update

First paragraph, on ONE line however long it runs.

Second paragraph, also one line.
```

**One paragraph per line. Never hard-wrap.** Partner Center renders every
newline in this field as a real line break, so prose wrapped at 78 characters
— which is what it looks like drafted in a markdown fence — reaches the public
Store page broken mid-sentence on every line. `set-notes.js` refuses notes
that fail this check, because the mistake is invisible until it is published.

The kept copy of the wording lives in
`vesopa_epos/docs/store-listing-<version>.md`; the `notes-*.txt` files here are
generated from it and are gitignored.

### Two traps

1. **The new package must not share a file name with the one it replaces.**
   Replacing a package means listing the old one `PendingDelete` and the new
   one `PendingUpload` — and all three Vesopa msix files come out of the same
   config, so both entries had the same name. That is ambiguous to the Store
   and read as a submission with no package in it. `STAGE_VERSION` stamps the
   version into the name; `stage.js` refuses to stage if the name it is
   about to add is already in the submission.
2. **"The PUT did not throw" is not "the file is there."** The upload is a
   blind PUT to a SAS URL that returns no useful body. Read the blob back with
   a HEAD and compare byte counts.

### A new app's first submission

It cannot be done from here. Reserving a name makes Partner Center open
"Submission 1" for the app, and the API will read that draft but not write
it: a PUT returns `409 InvalidState` — *"Cannot update the submission because
it is in the state 'None'. If you need to change the submission, delete the
submission and create a new one."* A GET of it carries no `fileUploadUrl`
either, so there is nowhere to send a package. And "create a new one" is no
way round it: Microsoft requires an app to have one completed submission,
with its age rating, before the API can create submissions for it — and the
age rating questionnaire exists only in Partner Center.

So a new app's first release is typed into Partner Center by hand. Vesopa
Express (9N5W5VLP2948, September 2026) went that way; what was typed is
`listings/express-1.0.0.0.json` (and `listings/express-eula.txt`). From its
second release it is `stage.js` / `commit.js` like the others, under the name
`vesopa-express`.

## Safety notes

- **Don't mix API and Partner Center UI edits** on the same submission —
  Microsoft's own docs warn this can leave a submission in an error state.
  Once you create a submission via the API, keep editing it via the API
  until it's committed or deleted.
- `commitSubmission` is the only call that sends anything to Microsoft for
  real review/publishing. Everything before it (`createSubmission`,
  `updateSubmission`, uploading files) only edits a draft that lives in
  your Partner Center account and is safe to inspect there before
  committing.
- A single-shot blob upload (`zipAndUploadFiles`) supports files up to
  256 MB. If Vesopa EPOS/Display/Kitchen packages ever exceed that, switch
  to the `@azure/storage-blob` SDK's block-upload APIs against the same
  `fileUploadUrl`.

## Reference docs

- [Overview / prerequisites / auth](https://learn.microsoft.com/en-us/windows/uwp/monetize/create-and-manage-submissions-using-windows-store-services)
- [Manage app submissions (REST reference)](https://learn.microsoft.com/en-us/windows/uwp/monetize/manage-app-submissions)
- [Get app data](https://learn.microsoft.com/en-us/windows/uwp/monetize/get-app-data)
