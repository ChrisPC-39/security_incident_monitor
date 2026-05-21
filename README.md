# Security Monitor

A personal supply-chain security dashboard — Android app + home screen widget + automated GitHub scraper.

The scraper runs every 4 hours via GitHub Actions, scans a configurable list of GitHub repositories for security-related keywords in issues, and writes findings to Firestore. The Android app and home screen widget pull from that same Firestore collection in real time.

---

## How it works

```
GitHub Issues
     │
     ▼
scraper/scraper.py  ──(GitHub Actions, every 4 h)──▶  Firestore "findings" collection
                                                              │
                                          ┌───────────────────┴──────────────────┐
                                          ▼                                       ▼
                                  Flutter app                           Android home screen widget
                              (live stream of all                    (pill widget, alerts on new
                               findings, last 7 days)                 findings since last app open)
```

---

## Repository structure

```
security_monitor/
├── lib/
│   └── main.dart                  Flutter app — findings list screen
├── android/
│   └── app/src/main/
│       ├── kotlin/.../
│       │   ├── MainActivity.kt            Marks findings as read on app open
│       │   ├── SecurityWidgetProvider.kt  Renders the home screen widget
│       │   ├── RefreshWorker.kt           WorkManager job — fetches Firestore hourly
│       │   └── RefreshWidgetReceiver.kt   Handles manual ↺ refresh tap
│       ├── res/
│       │   ├── layout/security_widget_layout.xml
│       │   ├── xml/security_widget_info.xml
│       │   └── drawable/widget_bg_*.xml   Pill background drawables (4 states)
│       └── AndroidManifest.xml
├── scraper/
│   ├── scraper.py      Main scraping script
│   ├── repos.txt       List of GitHub repos to monitor
│   ├── keywords.txt    Keywords to search for (with optional severity overrides)
│   └── requirements.txt
├── .github/
│   └── workflows/
│       └── scraper.yml   GitHub Actions cron workflow (every 4 hours)
└── .gitignore
```

---

## Firestore data model

Collection: **`findings`**

| Field | Type | Description |
|---|---|---|
| `repo` | string | `owner/repo-name` |
| `keyword` | string | The matched keyword |
| `url` | string | GitHub issue URL |
| `date` | timestamp | When the finding was recorded |
| `severity` | string | `critical` \| `high` \| `medium` \| `low` |
| `snippet` | string | Text excerpt around the keyword |
| `issue_number` | number | GitHub issue number |
| `issue_title` | string | Issue title (truncated to 200 chars) |

Document IDs are deterministic (SHA-256 of repo + URL + keyword), so running the scraper multiple times never creates duplicates.

Findings older than 7 days are automatically excluded from both the app and the widget. To enable server-side cleanup, configure a **Firestore TTL policy** on the `date` field (Firebase console → Firestore → TTL).

---

## Setup

### 1. Firebase

1. Create a Firebase project at [console.firebase.google.com](https://console.firebase.google.com)
2. Add an Android app with package ID `com.exo.sec_monitor.security_monitor`
3. Download `google-services.json` and place it at `android/app/google-services.json`
4. Enable **Firestore Database** in the Firebase console (start in production mode)

### 2. Flutter app

```bash
flutter pub get
flutter run
```

> If you use `flutterfire configure` to generate `firebase_options.dart`, update `Firebase.initializeApp()` in `lib/main.dart` to `Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform)`.

### 3. Home screen widget

Build and install the app, then long-press your Android home screen → Widgets → find **Security Monitor**. The widget is designed as a 2×1 pill and refreshes automatically every hour via WorkManager. Tap ↺ to refresh immediately.

**Widget states:**

| State | Appearance |
|---|---|
| No unread findings | Light/dark pill (follows system theme), "No issues" |
| Unread findings exist | Soft amber pill, "N issue(s) found" |

Opening the app marks all current findings as read and resets the widget to "No issues" until a newer finding arrives.

### 4. Scraper

#### Local development

```bash
cd scraper
pip install -r requirements.txt

export GH_PAT=your_github_pat
export FIREBASE_SERVICE_ACCOUNT_PATH=/path/to/serviceAccount.json

python scraper.py
```

#### Configure repos

Edit `scraper/repos.txt` — add one repo per line in either format:

```
owner/repo
https://github.com/owner/repo
```

#### Configure keywords

Edit `scraper/keywords.txt`. Each line is a keyword, optionally with a severity override:

```
supply-chain attack            # severity auto-inferred as "critical"
hardcoded secret::medium       # severity forced to "medium"
```

Auto-inferred severity is based on a built-in keyword → severity map in `scraper.py`. Anything not matched defaults to `medium`.

---

## GitHub Actions setup

The scraper runs automatically every 4 hours. To enable it, add two secrets to your repository (**Settings → Secrets and variables → Actions**):

| Secret | How to get it |
|---|---|
| `GH_PAT` | GitHub → Settings → Developer settings → Personal access tokens → Generate new token (classic). Scopes: `public_repo`, or full `repo` if monitoring private repos. |
| `FIREBASE_SERVICE_ACCOUNT` | Firebase console → Project settings → Service accounts → Generate new private key. Paste the **entire contents** of the downloaded JSON file. |

Trigger a manual run from **Actions → Security Monitor Scraper → Run workflow** to verify everything is wired up before relying on the schedule.

---

## Ignored files

The following are excluded from version control via `.gitignore` and must be added locally:

- `android/app/google-services.json` — Android Firebase config
- `lib/firebase_options.dart` — generated by `flutterfire configure`
- `scraper/serviceAccount.json` — Firebase Admin SDK key
- `.env` / `scraper/.env` — local environment variables
