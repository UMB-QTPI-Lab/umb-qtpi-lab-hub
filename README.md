# QTPI Lab Hub

The lab's equipment database, lab notebook, projects, data register, references and files, all in one installable app.

- **App:** static site (`index.html`, `config.js`, `sw.js`, `manifest.webmanifest`, `icons/`, `vendor/supabase.js`). Host anywhere that serves static files (GitHub Pages).
- **Backend:** Supabase project `cyrfhohbcjkcbrfeiiig` in the *QTPI Lab* organization (database, sign-in, file storage).
- **Database setup:** `supabase/setup.sql`. Run once in the Supabase SQL Editor; safe to re-run.
- **Keep-alive:** `.github/workflows/keep-alive.yml` pings the database every 3 days so the free project never pauses.

## Roles
| Role | Can do |
|---|---|
| Editor | Everything, plus manage people, change the lab structure, unlock signed entries, delete files |
| Contributor | Add and edit equipment, entries, projects, data and references; upload files; sign entries |
| Viewer | Read only |

Only emails invited in **Settings → People** can create an account.

## Handing it over
Ownership lives in the Supabase organization *QTPI Lab* and the GitHub repository. Invite the PI as an owner of both, and make them an Editor in the app.

## Data model
Each record type is a table (`equipment`, `entries`, `projects`, `datasets`, `refs`, `logs`, `config`) with a JSON `data` column, so new fields can be added in the app without database changes. `members` and `invites` hold people and roles. Files live in the private `lab-files` storage bucket (50 MB per file on the free plan).
