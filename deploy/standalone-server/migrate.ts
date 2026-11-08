import "dotenv/config";
import mysql from "mysql2/promise";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { drizzle } from "drizzle-orm/mysql2";
import { migrate } from "drizzle-orm/mysql2/migrator";

const databaseUrl = process.env.DATABASE_URL;
if (!databaseUrl) throw new Error("DATABASE_URL is required to initialize ELMS.");

const connection = await mysql.createConnection(databaseUrl);
try {
  const migrationDirectory = path.join(path.dirname(fileURLToPath(import.meta.url)), "migrations");
  await migrate(drizzle(connection), { migrationsFolder: migrationDirectory });
  console.log("ELMS database migrations are current.");
} finally {
  await connection.end();
}
