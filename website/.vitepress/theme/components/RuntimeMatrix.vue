<script setup lang="ts">
type Cell = "yes" | "no" | "planned" | "partial";

interface Row {
  runtime: string;
  status?: "shipping" | "experimental" | "planned";
  notes?: string;
  capabilities: Record<string, Cell>;
}

defineProps<{
  capabilities: string[];
  rows: Row[];
  caption?: string;
}>();

const CELL_GLYPH: Record<Cell, string> = {
  yes: "✓",
  no: "—",
  planned: "◌",
  partial: "◐",
};

function cellLabel(c: Cell) {
  return CELL_GLYPH[c] ?? "—";
}
</script>

<template>
  <div class="rm-shell">
    <div class="rm-wrap">
      <table class="rm-table">
        <caption v-if="caption" class="rm-caption">
          {{
            caption
          }}
        </caption>
        <thead>
          <tr>
            <th scope="col">Runtime</th>
            <th
              v-for="cap in capabilities"
              :key="cap"
              scope="col"
              class="rm-cap-head"
            >
              {{ cap }}
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="row in rows" :key="row.runtime">
            <th scope="row" class="rm-row-head">
              <div class="rm-runtime-row">
                <span class="rm-runtime">{{ row.runtime }}</span>
                <span
                  v-if="row.status"
                  class="rm-status"
                  :data-status="row.status"
                >
                  {{ row.status }}
                </span>
              </div>
              <div v-if="row.notes" class="rm-notes">{{ row.notes }}</div>
            </th>
            <td
              v-for="cap in capabilities"
              :key="cap"
              :data-cell="row.capabilities[cap] ?? 'no'"
              :title="`${row.runtime} · ${cap}: ${row.capabilities[cap] ?? 'no'}`"
            >
              {{ cellLabel(row.capabilities[cap] ?? "no") }}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    <div class="rm-legend" aria-label="Legend">
      <span><b>✓</b> yes</span>
      <span><b>◐</b> partial</span>
      <span><b>◌</b> planned</span>
      <span><b>—</b> no</span>
    </div>
  </div>
</template>

<style scoped>
.rm-shell {
  margin: 1rem 0 1.5rem;
}

.rm-wrap {
  overflow-x: auto;
  border: 1px solid var(--vp-c-divider);
  border-radius: 0;
  background: var(--glue-surface);
}

.rm-table {
  inline-size: 100%;
  border-collapse: collapse;
  font-size: 0.88rem;
  margin: 0;
}

.rm-caption {
  caption-side: bottom;
  text-align: left;
  padding: 0.6rem 0.85rem;
  border-top: 1px solid var(--vp-c-divider);
  color: var(--vp-c-text-3);
  font-size: 0.78rem;
}

.rm-table th,
.rm-table td {
  border-bottom: 1px solid var(--vp-c-divider);
  border-inline-end: 1px solid var(--vp-c-divider);
  padding: 0.5rem 0.58rem;
  text-align: center;
  vertical-align: middle;
}

.rm-table th:last-child,
.rm-table td:last-child {
  border-inline-end: none;
}

.rm-table tbody tr:last-child th,
.rm-table tbody tr:last-child td {
  border-bottom: none;
}

.rm-table tbody tr:hover th,
.rm-table tbody tr:hover td {
  background: rgba(255, 255, 255, 0.015);
}

.rm-table thead th {
  background: var(--glue-canvas);
}

.rm-table th:first-child {
  position: sticky;
  inset-inline-start: 0;
  z-index: 2;
  background: var(--glue-surface);
  min-inline-size: 168px;
  max-inline-size: 210px;
}

.rm-table thead th:first-child {
  background: var(--glue-canvas);
  z-index: 3;
}

.rm-cap-head {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--vp-c-text-3);
  font-weight: 500;
  letter-spacing: 0.02em;
  white-space: nowrap;
}

.rm-row-head {
  text-align: left;
  font-weight: 400;
}

.rm-runtime-row {
  display: flex;
  align-items: baseline;
  gap: 0.5rem;
}

.rm-runtime {
  font-family: var(--vp-font-family-mono);
  font-size: 0.84rem;
  font-weight: 600;
  color: var(--vp-c-text-1);
}

.rm-status {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--vp-c-text-3);
  text-transform: lowercase;
}

.rm-status[data-status="shipping"] {
  color: var(--glue-success);
}
.rm-status[data-status="experimental"] {
  color: var(--glue-accent);
}

.rm-notes {
  font-size: 0.75rem;
  color: var(--vp-c-text-3);
  margin-top: 0.2rem;
  line-height: 1.4;
}

.rm-table td[data-cell="yes"] {
  color: var(--glue-success);
  font-weight: 600;
}
.rm-table td[data-cell="partial"] {
  color: var(--glue-accent);
}
.rm-table td[data-cell="planned"],
.rm-table td[data-cell="no"] {
  color: var(--vp-c-text-3);
}

.rm-legend {
  margin-top: 0.55rem;
  display: flex;
  gap: 1rem;
  flex-wrap: wrap;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--vp-c-text-3);
}

.rm-legend b {
  margin-inline-end: 0.3rem;
  color: var(--vp-c-text-2);
}
</style>
