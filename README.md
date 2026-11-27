# Docker images for the Trivy / Grype comparison

SoftSec Assignment 2, Group 1. *Comparative Vulnerability Assessment of Docker Image Variants Using Trivy and Grype.*

This folder contains the **15 Docker images** we scan with Trivy and Grype: **4 used in our two anchor papers** and **11 popular images** from Docker Hub, Quay.io and the Microsoft Container Registry. They are existing, published images, pulled exactly as published. Nothing is built or changed.

| File | What it is |
|---|---|
| `images.csv` | The list of the 15 images: exact tag, which paper it comes from, registry, expected digest, and why it was picked. Open it in Excel to read it. |
| `pull_images.ps1` | **Windows:** downloads all 15 images and checks them. This is the only thing you need to run. |
| `pull_images.sh` | **Linux / macOS:** the same script for bash. Same steps, same output file. |
| `pulled_digests.csv` | Created by the script. It records exactly which image versions were downloaded. Keep it; it is our evidence of what was scanned. |
| `results/` | Created when you scan (see *Using the images with Trivy and Grype*): database versions and the JSON reports. Not committed to git (see `.gitignore`). |
| `.gitignore` | Keeps the contents of `results/` out of the git repository. |

---

## How to use it

### Step 1: start Docker

**Windows:**

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) if you don't have it.
2. Start it and wait until the bottom-left corner says **Engine running**.
3. It must be in **Linux containers** mode, which is the default. If you're not sure, the script checks it for you.

**Linux:** you can use either Docker Desktop or the plain Docker Engine.

* Check that Docker is running with `docker info`. If it isn't, start it with `sudo systemctl start docker`.
* If `docker info` says *permission denied*, add yourself to the `docker` group once (`sudo usermod -aG docker $USER`, then log out and back in), or run the script with `sudo`.

You need about **15 GB of free disk space**.

### Step 2: open a terminal in this folder

**Windows:** in File Explorer, open the `Assigment2` folder, click the address bar, type `powershell` and press **Enter**. A PowerShell window opens in this folder.

**Linux:** open a terminal and `cd` into the `Assigment2` folder.

### Step 3: run the script

**Windows (PowerShell):**

```powershell
powershell -ExecutionPolicy Bypass -File .\pull_images.ps1
```

(`-ExecutionPolicy Bypass` only lets this one script run. It doesn't change any Windows setting.)

**Linux / macOS:**

```bash
bash pull_images.sh
```

Both scripts do exactly the same thing and write the same `pulled_digests.csv`.

The script:

1. checks that Docker is running,
2. downloads the 15 images one by one, showing `[1/15] python:3.7.6-stretch`, `[2/15] ...`,
3. checks the 5 images that have a known digest still match it,
4. saves `pulled_digests.csv` and prints a summary like this:

```
id              pulled digest_check
--              ------ ------------
python-3.7.6    yes    MATCH
ruby-3.4.1      yes    MATCH
...
nginx-1.31.10   yes    no expected digest
...
Pulled: 15 of 15.   Digest MISMATCH: 0.   Details saved to pulled_digests.csv
```

The first run downloads several GB, so give it some time. Running it again is quick, because images you already have aren't downloaded again.

### What the `digest_check` column means

| Value | Meaning |
|---|---|
| `MATCH` | You have exactly the image listed in `images.csv` (the same bytes the papers scanned, for the paper images). |
| `no expected digest` | Normal for the current images. Their tag can be rebuilt upstream, so `pulled_digests.csv` records which version you got. |
| `MISMATCH` | The registry now serves a different build of that tag. The image is still usable; just mention it in the report. |
| `could not check` | The image was pulled, but the registry digest couldn't be read. Usually that's a network hiccup, so re-run. On Linux it can also mean `docker buildx` isn't installed (install the `docker-buildx-plugin` package), or neither `python3` nor `jq` is available. |
| `NOT PULLED` | The download failed. See *Troubleshooting* below. |

### Pulling only some images

Use the ids from the first column of `images.csv`, separated by commas:

```powershell
powershell -ExecutionPolicy Bypass -File .\pull_images.ps1 -Only redis-8.8.0,nginx-1.31.10
```

```bash
bash pull_images.sh --only redis-8.8.0,nginx-1.31.10
```

### Checking that you have them

```
docker images
```

---

## Using the images with Trivy and Grype (example)

Once the images are pulled, both scanners can read them straight from Docker. Nothing needs installing, because the scanners run as containers too. Trivy 0.76.2 and Grype v0.122.1 were the latest releases on Docker Hub as of 27 Nov 2026.

For results that can be compared, every scan must use:

* **the same, frozen vulnerability databases.** Download them once, record their dates, and don't let either tool update them while you scan. Otherwise results drift between scans made on different days. (Paper 1 used a fixed database snapshot for the same reason.)
* **the linux/amd64 image that `pull_images` downloaded and verified.** The scanners must read the local image, not pull a fresh copy from the registry.

### Step A: download both databases once

Run these once, before the first scan. The same commands work in PowerShell and in a Linux terminal.

```
docker volume create trivy-cache
docker volume create grype-cache
docker run --rm -v trivy-cache:/cache aquasec/trivy:0.76.2 image --cache-dir /cache --download-db-only
docker run --rm -v trivy-cache:/cache aquasec/trivy:0.76.2 image --cache-dir /cache --download-java-db-only
docker run --rm -v grype-cache:/cache -e GRYPE_DB_CACHE_DIR=/cache anchore/grype:v0.122.1 db update
```

* Trivy has **two** databases. The Java one is needed for images with Java libraries (`tomcat`, `keycloak`), so both are downloaded.
* The databases live in the Docker volumes `trivy-cache` and `grype-cache`. They stay there between runs until you delete the volumes.

### Step B: record which database versions you used

**PowerShell:**

```powershell
New-Item -ItemType Directory -Force results | Out-Null
docker run --rm -v trivy-cache:/cache aquasec/trivy:0.76.2 version --cache-dir /cache | Out-File -Encoding utf8 results\db_versions.txt
docker run --rm -v grype-cache:/cache -e GRYPE_DB_CACHE_DIR=/cache anchore/grype:v0.122.1 db status | Out-File -Append -Encoding utf8 results\db_versions.txt
```

**Linux:**

```bash
mkdir -p results
docker run --rm -v trivy-cache:/cache aquasec/trivy:0.76.2 version --cache-dir /cache > results/db_versions.txt
docker run --rm -v grype-cache:/cache -e GRYPE_DB_CACHE_DIR=/cache anchore/grype:v0.122.1 db status >> results/db_versions.txt
```

`results/db_versions.txt` then shows the build dates of both Trivy databases and the Grype database. Those dates go in the report.

### Step C: scan an image

The example scans the Paper 1 image and saves JSON reports into `results/`.

**PowerShell:**

```powershell
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/cache -v "${PWD}/results:/out" `
  aquasec/trivy:0.76.2 image --cache-dir /cache --skip-db-update --skip-java-db-update `
  --image-src docker --platform linux/amd64 --scanners vuln --timeout 30m `
  -f json -o /out/trivy_python-3.7.6.json python:3.7.6-stretch

docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v grype-cache:/cache -v "${PWD}/results:/out" `
  -e GRYPE_DB_CACHE_DIR=/cache -e GRYPE_DB_AUTO_UPDATE=false -e GRYPE_DB_VALIDATE_AGE=false -e GRYPE_CHECK_FOR_APP_UPDATE=false -e GRYPE_PRETTY=true `
  anchore/grype:v0.122.1 docker:python:3.7.6-stretch --platform linux/amd64 -o json --file /out/grype_python-3.7.6.json
```

**Linux:**

```bash
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/cache -v "$PWD/results:/out" \
  aquasec/trivy:0.76.2 image --cache-dir /cache --skip-db-update --skip-java-db-update \
  --image-src docker --platform linux/amd64 --scanners vuln --timeout 30m \
  -f json -o /out/trivy_python-3.7.6.json python:3.7.6-stretch

docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v grype-cache:/cache -v "$PWD/results:/out" \
  -e GRYPE_DB_CACHE_DIR=/cache -e GRYPE_DB_AUTO_UPDATE=false -e GRYPE_DB_VALIDATE_AGE=false -e GRYPE_CHECK_FOR_APP_UPDATE=false -e GRYPE_PRETTY=true \
  anchore/grype:v0.122.1 docker:python:3.7.6-stretch --platform linux/amd64 -o json --file /out/grype_python-3.7.6.json
```

For another image, replace `python:3.7.6-stretch` with a value from the `image` column of `images.csv`, and `python-3.7.6` in the file names with its `id`.

What the options do:

| Option | Why |
|---|---|
| `-v trivy-cache:/cache`, `-v grype-cache:/cache` with `--cache-dir /cache` / `GRYPE_DB_CACHE_DIR=/cache` | Use the databases from Step A instead of downloading new ones. The Grype image has no home folder, so its database location must be set explicitly. |
| `--skip-db-update --skip-java-db-update` (Trivy), `GRYPE_DB_AUTO_UPDATE=false` (Grype) | Freeze both databases, so every scan uses the versions recorded in Step B. |
| `GRYPE_DB_VALIDATE_AGE=false` | By default Grype refuses a database older than about 5 days. This keeps the frozen database usable for the whole experiment. |
| `GRYPE_PRETTY=true` | Grype normally writes its JSON report as one very long line, which editors like VS Code can't open. This spreads it over many lines. The content is the same. |
| `--image-src docker` (Trivy), `docker:` prefix (Grype) | Read the image from your local Docker only, never from the registry. |
| `--platform linux/amd64` | Grype picks the amd64 image even on an ARM machine (e.g. an Apple Silicon Mac). The images were already pulled as amd64 only. |
| `--scanners vuln` | Trivy looks for vulnerabilities only, not secrets or misconfigurations, so it is comparable with Grype. |
| `--timeout 30m` | Trivy's default timeout is too short for large images. Paper 1 used 30 minutes for the same reason. |
| `-f json -o …`, `-o json --file …` | Save the full reports as JSON in `results/`. |

To start again with fresh databases later, run `docker volume rm trivy-cache grype-cache`, then repeat Steps A and B. Re-scan every image afterwards, so all results use the same databases.

---

## Troubleshooting

| Message | Fix |
|---|---|
| `running scripts is disabled on this system` | You ran `.\pull_images.ps1` directly. Use the full command from Step 3 instead. |
| `Docker is not running` | Windows: start Docker Desktop and wait for *Engine running*. Linux: `sudo systemctl start docker`. |
| `you are not allowed to use Docker` / `permission denied` (Linux) | Run `sudo usermod -aG docker $USER`, then log out and back in. Or run `sudo bash pull_images.sh`. |
| `Windows-containers mode` / `no matching manifest for windows` | Right-click the Docker tray icon and choose **Switch to Linux containers**. |
| `toomanyrequests` (Docker Hub rate limit) | Run `docker login` with any free Docker Hub account, then re-run with `-Only` (Windows) or `--only` (Linux) for the images that failed. |
| `no space left on device` | Free some disk space, or in Docker Desktop go to *Settings, Resources* and raise the disk limit. |
| A timeout or network error on one image | Re-run with `-Only <that id>` (Windows) or `--only <that id>` (Linux). |
| Trivy: `--skip-db-update cannot be specified on the first run` or Java DB errors | Step A wasn't run, or a different volume name was used. Run Step A. |
| Grype: `database does not exist` or `no vulnerability database` | Same: run Step A, and keep `-e GRYPE_DB_CACHE_DIR=/cache -v grype-cache:/cache` in every Grype command. |

---

## The images

### From the papers (4 images)

| Image | Paper | Why |
|---|---|---|
| `python:3.7.6-stretch` | P1 (Boles et al.) | Paper 1's largest Trivy/Grype gap: Trivy 3,208 vs Grype 5,724 findings. Re-scanning it tests directly whether that gap still holds |
| `ruby:3.4.1` | P2 | Application-runtime layer. P2 credits most of its minimisation effect to Ruby |
| `redis:8.8.0` | P2 | Data-storage layer |
| `haproxy:3.0.2` | P2 | Communication / proxy layer |

The three Paper 2 picks cover the three layers P2 sampled from. `python:3.7.6-stretch`, `ruby:3.4.1` and `haproxy:3.0.2` are **frozen tags** that haven't been rebuilt since the papers scanned them, so they should be the same bytes the authors scanned. `redis:8.8.0` was rebuilt on 16 Jul 2026, after P2 retrieved it on 14 Jun 2026, so its bytes may differ. The `hub_amd64_digest` column in `images.csv` records the exact digest we expect, and the script checks it.

### Added (11 images)

| Image | Registry | What it is | OS / ecosystem |
|---|---|---|---|
| `nginx:1.31.10` | Docker Hub official | Web server / reverse proxy | Debian 13 |
| `postgres:19.0` | Docker Hub official | Relational DB | Debian 13 + Go helper |
| `mysql:9.7.4` | Docker Hub official | Relational DB (LTS) | Oracle Linux 9 (RPM) |
| `mongo:9.0.8` | Docker Hub official | Document DB | Ubuntu 26.04 |
| `rabbitmq:4.4.1` | Docker Hub official | Message broker | Ubuntu + Erlang |
| `tomcat:11.0.29` | Docker Hub official | Java app server | Ubuntu 26.04 + JDK 25, JARs |
| `wordpress:7.1.5` | Docker Hub official | CMS web app | Debian + PHP 8.3 |
| `node:26.13.1` | Docker Hub official | JavaScript runtime (LTS) | Debian 13 + npm |
| `grafana/grafana:13.3.2` | Docker Hub, verified publisher | Monitoring dashboard | Alpine + Go + JS |
| `quay.io/keycloak/keycloak:26.8.2` | Quay.io (vendor) | Identity / auth server | Red Hat UBI 9 + Java |
| `mcr.microsoft.com/dotnet/aspnet:10.0.15` | Microsoft Container Registry | .NET 10 LTS web runtime | Debian 13 + NuGet |

**How these were picked:** widely used images of real services (databases, web servers, a broker, app servers, auth, monitoring), each pinned to an exact version tag. Between them they cover:

* **OS families:** Debian, Ubuntu, Alpine, Oracle Linux and Red Hat UBI.
* **Language ecosystems:** pip, gems, npm, Maven/JARs, PHP, Go, Erlang and NuGet.

That spread matters for RQ1, because Trivy and Grype disagree most on language packages and non-Debian distros. The tags of the 11 current images can be rebuilt upstream, so record the digest you actually pulled (`pulled_digests.csv` does this for you).

## Notes for the report

* **EOL OS:** `python:3.7.6-stretch` runs on Debian 9, which is end-of-life. Scanner feeds for EOL releases may be incomplete.
* **Same bytes, newer knowledge:** the frozen paper images are unchanged, but vulnerability data has grown since the papers were written, so they will show more known CVEs today than the papers reported.
* **Paper 2 limitations we found:**
  * On linux/amd64, `caddy:2.9.1` and `caddy:2.9.1-alpine` are the same image (digest `sha256:cf1bd22f…`). So P2's "Caddy unchanged" result in a strictly matched pair compared an image with itself.
  * Some of P2's "standard" images (InfluxDB, Redis, HAProxy) are built on `debian:*-slim`.
