# QTPI Lab Hub

The lab's equipment database, lab notebook, projects, data register, references and files, all in one installable app.

**Open it:** https://umb-qtpi-lab.github.io/umb-qtpi-lab-hub/

## What's in this repository
| File | What it is |
|---|---|
| `index.html` | The app |
| `config.js` | Connection to the lab's Supabase project (public values) |
| `supabase.js` | Supabase client library (v2.118.0) |
| `sw.js`, `manifest.webmanifest`, `*.png` | Makes the app installable, plus its icons |
| `setup.sql` | Database setup. Run once in the Supabase SQL Editor; safe to re-run |
| `keep-alive.yml` | Reference copy of `.github/workflows/keep-alive.yml` |
| `.github/workflows/keep-alive.yml` | Pings the database every 3 days so the free Supabase project never pauses |

Pushing to `main` redeploys the site through GitHub Pages in about a minute. Lab data lives in Supabase, never in this repository.

## Backend
Supabase project `cyrfhohbcjkcbrfeiiig` in the **QTPI Lab** organization: database, sign-in and file storage (private `lab-files` bucket, 50 MB per file on the free plan).

## Roles
| Role | Can do |
|---|---|
| Editor | Everything, plus manage people, change the lab structure, unlock signed entries, delete files |
| Contributor | Add and edit equipment, entries, projects, data and references; upload files; sign entries |
| Viewer | Read only |

Only emails invited in **Settings → People** can create an account.

## Handing it over
Ownership lives in the GitHub organization **UMB-QTPI-Lab** and the Supabase organization **QTPI Lab**. Invite the PI as an owner of both, and make them an Editor in the app.

## Data model
Each record type is a table (`equipment`, `entries`, `projects`, `datasets`, `refs`, `logs`, `config`) with a JSON `data` column, so new fields can be added in the app without database changes. `members` and `invites` hold people and roles.
