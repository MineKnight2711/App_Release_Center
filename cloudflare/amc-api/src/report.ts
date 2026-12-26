import compiled from '../.wrangler/rust/wasm32-unknown-unknown/release/amc_api_report.wasm';

interface ReportExports {
  memory: WebAssembly.Memory;
  sql_ptr(team: number): number;
  sql_len(team: number): number;
  valid_days(days: number): number;
}
const report = new WebAssembly.Instance(compiled).exports as unknown as ReportExports;
const queries = [0, 1].map(team => new TextDecoder().decode(
  new Uint8Array(report.memory.buffer, report.sql_ptr(team), report.sql_len(team)),
));
export const validDays = (n: number) => Number.isInteger(n) && n > 0 && n <= 90 && !!report.valid_days(n);
export const featureSql = (team: string | null) => queries[team ? 1 : 0];
