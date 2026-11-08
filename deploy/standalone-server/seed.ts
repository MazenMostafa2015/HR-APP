import "dotenv/config";
import mysql from "mysql2/promise";
import { drizzle } from "drizzle-orm/mysql2";
import { eq } from "drizzle-orm";
import { departments, leaveTypes } from "../../drizzle/schema";

const databaseUrl = process.env.DATABASE_URL;
if (!databaseUrl) throw new Error("DATABASE_URL is required to initialize ELMS.");

const connection = await mysql.createConnection(databaseUrl);
const db = drizzle(connection);
try {
  const defaultDepartments = [
    { name: "Engineering", code: "ENG" },
    { name: "Operations", code: "OPS" },
  ];
  for (const department of defaultDepartments) {
    const existing = await db.select({ id: departments.id })
      .from(departments)
      .where(eq(departments.code, department.code))
      .limit(1);
    if (!existing.length) await db.insert(departments).values(department);
  }

  const defaultLeaveTypes = [
    { name: "Annual leave", code: "ANNUAL", color: "teal", annualAllowance: "20.00", requiresAttachment: false },
    { name: "Sick leave", code: "SICK", color: "red", annualAllowance: "12.00", requiresAttachment: true },
    { name: "Emergency leave", code: "EMERGENCY", color: "amber", annualAllowance: "5.00", requiresAttachment: false },
  ];
  for (const leaveType of defaultLeaveTypes) {
    const existing = await db.select({ id: leaveTypes.id })
      .from(leaveTypes)
      .where(eq(leaveTypes.code, leaveType.code))
      .limit(1);
    if (!existing.length) await db.insert(leaveTypes).values(leaveType);
  }

  console.log("ELMS baseline reference data is ready; no demo accounts or requests were created.");
} finally {
  await connection.end();
}
