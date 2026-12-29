<script setup lang="ts">
interface Model {
  id: string;
  provider: string;
  capabilities?: string[];
  recommended?: boolean;
  notes?: string;
}

defineProps<{
  models: Model[];
  caption?: string;
}>();

function displayCaps(caps?: string[]) {
  if (!caps) return [];
  return caps.filter((c) => c !== "chat");
}
</script>

<template>
  <div class="mt-wrap">
    <table class="mt-table">
      <caption v-if="caption" class="mt-caption">
        {{
          caption
        }}
      </caption>
      <thead>
        <tr>
          <th scope="col">Model</th>
          <th scope="col">Capabilities</th>
          <th scope="col">Notes</th>
        </tr>
      </thead>
      <tbody>
        <tr
          v-for="m in models"
          :key="`${m.provider}/${m.id}`"
          :class="{ 'mt-recommended': m.recommended }"
        >
          <td class="mt-id">
            <code>{{ m.provider }}/{{ m.id }}</code>
            <span v-if="m.recommended" class="mt-badge" title="Recommended"
              >★</span
            >
          </td>
          <td class="mt-caps">
            <span
              v-for="c in displayCaps(m.capabilities)"
              :key="c"
              class="mt-cap"
              >{{ c }}</span
            >
          </td>
          <td class="mt-notes">{{ m.notes ?? "" }}</td>
        </tr>
      </tbody>
    </table>
  </div>
</template>

<style scoped>
.mt-wrap {
  overflow-x: auto;
  margin: 1rem 0 1.5rem;
  border: 1px solid var(--vp-c-divider);
  border-radius: 6px;
  background: var(--glue-surface);
}

.mt-table {
  inline-size: 100%;
  border-collapse: collapse;
  font-size: 0.9rem;
  margin: 0;
}

.mt-caption {
  caption-side: bottom;
  text-align: left;
  padding: 0.6rem 0.85rem;
  border-top: 1px solid var(--vp-c-divider);
  color: var(--vp-c-text-3);
  font-size: 0.78rem;
}

.mt-table th,
.mt-table td {
  border-bottom: 1px solid var(--vp-c-divider);
  padding: 0.65rem 0.85rem;
  text-align: left;
  vertical-align: middle;
}

.mt-table tbody tr:last-child td {
  border-bottom: none;
}

.mt-table tbody tr:hover td {
  background: rgba(255, 255, 255, 0.015);
}

.mt-table th {
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  color: var(--vp-c-text-3);
  font-weight: 500;
  text-transform: uppercase;
  letter-spacing: 0.06em;
  background: var(--glue-canvas);
}

.mt-id {
  white-space: nowrap;
}

.mt-id code {
  font-family: var(--vp-font-family-mono);
  background: transparent;
  padding: 0;
  color: var(--vp-c-text-1);
  font-size: 0.82rem;
}

.mt-badge {
  margin-inline-start: 0.4rem;
  color: var(--glue-accent);
  font-size: 0.78rem;
}

.mt-caps {
  display: flex;
  flex-wrap: wrap;
  gap: 0.3rem;
}

.mt-cap {
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  line-height: 1.3;
  color: var(--vp-c-text-2);
  background: var(--vp-c-bg-soft);
  border: 1px solid var(--vp-c-divider);
  border-radius: 4px;
  padding: 0.08rem 0.38rem;
}

.mt-notes {
  color: var(--vp-c-text-2);
  font-size: 0.84rem;
  line-height: 1.45;
}
</style>
