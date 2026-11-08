import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { execFileSync, spawnSync } from "node:child_process";
import { pipeline } from "node:stream/promises";
import { Readable, Transform } from "node:stream";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const scriptsRoot = path.dirname(fileURLToPath(import.meta.url));
const outputDir = path.join(repoRoot, "release");
const payloadDir = path.join(outputDir, "standalone-server-payload");
const outputExe = path.join(outputDir, "SLL-Consult-ELMS-Server-Setup.exe");
const cacheDir = path.join(os.homedir(), ".cache", "elms-server-installer");
const mariaVersion = "11.8.9";
const nodeVersion = "22.23.4";
const winswVersion = "v2.12.0";
const resources = [
  {
    name: `MariaDB ${mariaVersion} Windows x64 ZIP`,
    url: `https://downloads.mariadb.org/rest-api/mariadb/${mariaVersion}/mariadb-${mariaVersion}-winx64.zip`,
    file: `mariadb-${mariaVersion}-winx64.zip`,
    sha256: "830c46727d9278eae212ae3eca44eeb9e71b2a68704e95f344a64fba7b1963f5",
  },
  {
    name: `MariaDB ${mariaVersion} matching source archive`,
    url: `https://downloads.mariadb.org/rest-api/mariadb/${mariaVersion}/mariadb-${mariaVersion}.tar.gz`,
    file: `mariadb-${mariaVersion}.tar.gz`,
    sha256: "2e015b7e91004142eda8b3a20d3ceb875cf2ae55e72603e7222cd497d4e56fc6",
  },
  {
    name: `Node.js ${nodeVersion} Windows x64 ZIP`,
    url: `https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}-win-x64.zip`,
    file: `node-v${nodeVersion}-win-x64.zip`,
    sha256: "cbc74b5e0982c9dbb41525fd8fb5dcd32fbee237863f7829072f4639a1ce5f20",
  },
  {
    name: `WinSW ${winswVersion} x64 service wrapper`,
    url: `https://github.com/winsw/winsw/releases/download/${winswVersion}/WinSW-x64.exe`,
    file: "WinSW-x64.exe",
    sha256: "05b82d46ad331cc16bdc00de5c6332c1ef818df8ceefcd49c726553209b3a0da",
  },
];

function log(message) {
  process.stdout.write(`${message}\n`);
}

function sha256File(filePath) {
  const hash = crypto.createHash("sha256");
  hash.update(fs.readFileSync(filePath));
  return hash.digest("hex");
}

async function download(resource) {
  const destination = path.join(cacheDir, resource.file);
  if (fs.existsSync(destination)) {
    const existingHash = sha256File(destination);
    if (!resource.sha256 || existingHash === resource.sha256) {
      log(`Using cached ${resource.name} (${fs.statSync(destination).size.toLocaleString()} bytes).`);
      return destination;
    }
    fs.rmSync(destination, { force: true });
  }

  log(`Downloading ${resource.name}...`);
  const response = await fetch(resource.url, { redirect: "follow", headers: { "User-Agent": "SLL-Consult-ELMS-Installer-Builder" } });
  if (!response.ok || !response.body) throw new Error(`Download failed for ${resource.name}: HTTP ${response.status}`);
  const temporary = `${destination}.part`;
  let received = 0;
  const progress = new Transform({
    transform(chunk, _encoding, callback) {
      received += chunk.length;
      if (received % (20 * 1024 * 1024) < chunk.length) log(`  ${Math.floor(received / (1024 * 1024))} MiB downloaded`);
      callback(null, chunk);
    },
  });
  await pipeline(Readable.fromWeb(response.body), progress, fs.createWriteStream(temporary));
  fs.renameSync(temporary, destination);
  const actualHash = sha256File(destination);
  if (resource.sha256 && actualHash !== resource.sha256) {
    fs.rmSync(destination, { force: true });
    throw new Error(`SHA-256 mismatch for ${resource.name}: expected ${resource.sha256}; got ${actualHash}`);
  }
  resource.downloadedSha256 = actualHash;
  log(`  SHA-256 ${actualHash}`);
  return destination;
}

function runPython(code, args = []) {
  const python = process.env.PYTHON || "python3";
  execFileSync(python, ["-c", code, ...args], { cwd: repoRoot, stdio: "inherit" });
}

function extractZip(zipPath, targetDirectory, mode) {
  fs.mkdirSync(targetDirectory, { recursive: true });
  const code = String.raw`import os, sys, zipfile
archive, destination, mode = sys.argv[1:4]
os.makedirs(destination, exist_ok=True)
with zipfile.ZipFile(archive) as z:
    if mode == "all":
        z.extractall(destination)
    else:
        wanted = ("node.exe", "LICENSE", "README.md", "LICENSE.txt")
        for name in z.namelist():
            parts = name.replace("\\", "/").split("/")
            if len(parts) == 2 and parts[0].startswith("node-v") and parts[1] in wanted:
                target = os.path.join(destination, parts[1])
                with z.open(name) as src, open(target, "wb") as out:
                    out.write(src.read())
`;
  runPython(code, [zipPath, targetDirectory, mode]);
}

function findFile(startDirectory, filename) {
  for (const entry of fs.readdirSync(startDirectory, { withFileTypes: true })) {
    const candidate = path.join(startDirectory, entry.name);
    if (entry.isFile() && entry.name.toLowerCase() === filename.toLowerCase()) return candidate;
    if (entry.isDirectory()) {
      const nested = findFile(candidate, filename);
      if (nested) return nested;
    }
  }
  return null;
}

function copyIfExists(source, destination) {
  if (fs.existsSync(source)) fs.copyFileSync(source, destination);
}

function copyMigrations(destination) {
  fs.mkdirSync(path.join(destination, "meta"), { recursive: true });
  for (const entry of fs.readdirSync(path.join(repoRoot, "drizzle"), { withFileTypes: true })) {
    if (entry.isFile() && entry.name.endsWith(".sql")) {
      fs.copyFileSync(path.join(repoRoot, "drizzle", entry.name), path.join(destination, entry.name));
    }
  }
  fs.copyFileSync(path.join(repoRoot, "drizzle", "meta", "_journal.json"), path.join(destination, "meta", "_journal.json"));
}

function listPayloadFiles(directory, base = directory) {
  const result = [];
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const target = path.join(directory, entry.name);
    if (entry.isDirectory()) result.push(...listPayloadFiles(target, base));
    else result.push({
      path: path.relative(base, target).split(path.sep).join("/"),
      bytes: fs.statSync(target).size,
      sha256: sha256File(target),
    });
  }
  return result;
}

function findMakensis() {
  if (process.env.MAKENSIS && fs.existsSync(process.env.MAKENSIS)) return process.env.MAKENSIS;
  const pathCheck = spawnSync("bash", ["-lc", "command -v makensis"], { encoding: "utf8" });
  if (pathCheck.status === 0 && pathCheck.stdout.trim()) return pathCheck.stdout.trim();
  const cacheRoot = path.join(os.homedir(), ".cache", "electron-builder");
  if (fs.existsSync(cacheRoot)) {
    const candidate = findFile(cacheRoot, "makensis");
    if (candidate) return candidate;
  }
  throw new Error("NSIS makensis was not found. Install NSIS 3 or set MAKENSIS to the makensis executable.");
}

fs.mkdirSync(cacheDir, { recursive: true });
fs.mkdirSync(outputDir, { recursive: true });
for (const entry of resources) await download(entry);
const mariaZip = path.join(cacheDir, resources[0].file);
const mariaSource = path.join(cacheDir, resources[1].file);
const nodeZip = path.join(cacheDir, resources[2].file);
const winswExe = path.join(cacheDir, resources[3].file);

fs.rmSync(payloadDir, { recursive: true, force: true });
fs.mkdirSync(payloadDir, { recursive: true });
for (const directory of ["server", "node", "database", "tools", "scripts", "licenses"]) {
  fs.mkdirSync(path.join(payloadDir, directory), { recursive: true });
}

log("Building the production web client...");
execFileSync(path.join(repoRoot, "node_modules", ".bin", "vite"), ["build"], { cwd: repoRoot, stdio: "inherit" });

log("Bundling the API server and database tools...");
const esbuild = path.join(repoRoot, "node_modules", ".bin", "esbuild");
for (const entry of ["entry", "migrate", "seed"]) {
  execFileSync(esbuild, [
    path.join(scriptsRoot, `${entry}.ts`),
    "--bundle", "--platform=node", "--packages=bundle", "--format=esm", "--target=node22",
    `--tsconfig=${path.join(repoRoot, "tsconfig.json")}`,
    `--outfile=${path.join(payloadDir, "server", entry === "entry" ? "index.mjs" : `${entry}.mjs`)}`,
  ], { cwd: repoRoot, stdio: "inherit" });
}
fs.cpSync(path.join(repoRoot, "dist", "public"), path.join(payloadDir, "server", "public"), { recursive: true });
copyMigrations(path.join(payloadDir, "server", "migrations"));

log("Extracting the official Windows x64 runtimes...");
const mariaExtract = path.join(os.tmpdir(), `elms-mariadb-${process.pid}`);
const nodeExtract = path.join(os.tmpdir(), `elms-node-${process.pid}`);
fs.rmSync(mariaExtract, { recursive: true, force: true });
fs.rmSync(nodeExtract, { recursive: true, force: true });
extractZip(mariaZip, mariaExtract, "all");
extractZip(nodeZip, path.join(payloadDir, "node"), "node-runtime");
const mariadbInstallTool = findFile(mariaExtract, "mariadb-install-db.exe");
if (!mariadbInstallTool) throw new Error("MariaDB Windows ZIP did not contain mariadb-install-db.exe.");
const mariaRoot = path.dirname(path.dirname(mariadbInstallTool));
const mariaDestination = path.join(payloadDir, "database", `mariadb-${mariaVersion}-winx64`);
fs.cpSync(mariaRoot, mariaDestination, { recursive: true });
if (!fs.existsSync(path.join(mariaDestination, "bin", "mariadbd.exe"))) throw new Error("MariaDB server executable is missing from the Windows ZIP.");
if (!fs.existsSync(path.join(payloadDir, "node", "node.exe"))) throw new Error("Node.js Windows runtime ZIP did not contain node.exe.");
fs.copyFileSync(mariaSource, path.join(payloadDir, "licenses", `mariadb-${mariaVersion}.tar.gz`));
fs.copyFileSync(winswExe, path.join(payloadDir, "tools", "WinSW-x64.exe"));

const licenseResponse = await fetch(`https://raw.githubusercontent.com/winsw/winsw/${winswVersion}/LICENSE.txt`);
if (!licenseResponse.ok) throw new Error(`Could not retrieve WinSW license text (HTTP ${licenseResponse.status}).`);
fs.writeFileSync(path.join(payloadDir, "licenses", "WinSW-LICENSE.txt"), await licenseResponse.text(), "utf8");
const mariaCopying = findFile(mariaDestination, "COPYING");
if (mariaCopying) fs.copyFileSync(mariaCopying, path.join(payloadDir, "licenses", "MariaDB-COPYING.txt"));
copyIfExists(path.join(repoRoot, "LICENSE"), path.join(payloadDir, "licenses", "ELMS-MIT-LICENSE.txt"));

fs.copyFileSync(path.join(scriptsRoot, "install-server.ps1"), path.join(payloadDir, "scripts", "install-server.ps1"));
fs.copyFileSync(path.join(scriptsRoot, "stop-services.ps1"), path.join(payloadDir, "scripts", "stop-services.ps1"));
fs.copyFileSync(path.join(scriptsRoot, "uninstall-server.ps1"), path.join(payloadDir, "scripts", "uninstall-server.ps1"));
fs.copyFileSync(path.join(scriptsRoot, "my.ini.template"), path.join(payloadDir, "database", "my.ini.template"));
fs.copyFileSync(path.join(scriptsRoot, "THIRD_PARTY_NOTICES.txt"), path.join(payloadDir, "THIRD_PARTY_NOTICES.txt"));
fs.copyFileSync(path.join(scriptsRoot, "OPERATIONS.txt"), path.join(payloadDir, "OPERATIONS.txt"));
fs.copyFileSync(path.join(scriptsRoot, "README.md"), path.join(payloadDir, "README.txt"));

const sourceManifest = resources.map(resource => ({
  name: resource.name,
  url: resource.url,
  sha256: resource.downloadedSha256 || resource.sha256 || sha256File(path.join(cacheDir, resource.file)),
}));
fs.writeFileSync(path.join(payloadDir, "vendor-manifest.json"), `${JSON.stringify(sourceManifest, null, 2)}\n`, "utf8");
const payloadManifest = {
  createdAt: new Date().toISOString(),
  target: "Windows 10 or later, x64",
  contents: ["Node.js server", "MariaDB database", "built ELMS web client", "database migrations and baseline data", "WinSW Windows services"],
  files: listPayloadFiles(payloadDir),
};
fs.writeFileSync(path.join(payloadDir, "payload-manifest.json"), `${JSON.stringify(payloadManifest, null, 2)}\n`, "utf8");

log("Compiling the single product-named Windows installer with NSIS...");
const makensis = findMakensis();
const nsisDir = path.dirname(path.dirname(makensis));
const nsisOutput = spawnSync(makensis, [
  "-V3",
  `-DPAYLOAD=${payloadDir.replaceAll(path.sep, "/")}`,
  `-DOUTPUT=${outputExe.replaceAll(path.sep, "/")}`,
  path.join(scriptsRoot, "setup.nsi"),
], { cwd: repoRoot, env: { ...process.env, NSISDIR: nsisDir }, encoding: "utf8", maxBuffer: 32 * 1024 * 1024 });
if (nsisOutput.stdout) process.stdout.write(nsisOutput.stdout);
if (nsisOutput.stderr) process.stderr.write(nsisOutput.stderr);
if (nsisOutput.status !== 0) throw new Error(`makensis failed with exit code ${nsisOutput.status}.`);
const header = fs.readFileSync(outputExe).subarray(0, 2).toString("ascii");
if (header !== "MZ") throw new Error("The produced Windows installer does not have a Windows executable header.");
log(`Created ${outputExe} (${(fs.statSync(outputExe).size / (1024 * 1024)).toFixed(1)} MiB).`);
log(`SHA-256 ${sha256File(outputExe)}`);
log("The bundled MariaDB source archive and notices are included for source availability and redistribution review.");
