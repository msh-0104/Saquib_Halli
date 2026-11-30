import { test, expect, APIRequestContext } from '@playwright/test';

type Task = {
  id: number;
  title: string;
  status: 'pending' | 'done';
  priority: number;
  due_date: string | null;
};

const runId = Date.now().toString(36);
const unique = (base: string) => `${base} ${runId}`;

async function createTask(request: APIRequestContext, title: string, extra: object = {}): Promise<Task> {
  const res = await request.post('/tasks', { data: { title, ...extra } });
  expect(res.status()).toBe(201);
  return await res.json();
}

const getTask = (request: APIRequestContext, id: number) => request.get(`/tasks/${id}`);
const updateTask = (request: APIRequestContext, id: number, patch: object) =>
  request.put(`/tasks/${id}`, { data: patch });
const deleteTask = (request: APIRequestContext, id: number) => request.delete(`/tasks/${id}`);
const searchTasks = (request: APIRequestContext, q: string, status: string) =>
  request.get('/tasks', { params: { q, status } });

test.describe('Todo Enhancements - API (Playwright)', () => {
  const createdIds: number[] = [];

  async function create(request: APIRequestContext, title: string, extra: object = {}) {
    const task = await createTask(request, title, extra);
    createdIds.push(task.id);
    return task;
  }

  test.afterEach(async ({ request }) => {
    while (createdIds.length) {
      await deleteTask(request, createdIds.pop()!);
    }
  });

  test('Health check (OpenAPI schema is served)', async ({ request }) => {
    const res = await request.get('/openapi.json');
    expect(res.ok()).toBeTruthy();
    const schema = await res.json();
    expect(schema.paths).toHaveProperty('/tasks');
    expect(schema.paths).toHaveProperty('/tasks/{task_id}');
  });

  // ---------------------------
  // User Story 1: Persistence
  // ---------------------------

  test('Created task can be fetched back by id', async ({ request }) => {
    // A real restart cannot be done from Playwright; ci/two_phase_persistence_test.ps1 covers that.
    const title = unique('Persisted task');
    const task = await create(request, title);
    const res = await getTask(request, task.id);
    expect(res.status()).toBe(200);
    const fetched = await res.json();
    expect(fetched.id).toBe(task.id);
    expect(fetched.title).toBe(title);
    expect(fetched.status).toBe('pending');
  });

  test('Create rejects empty title', async ({ request }) => {
    const res = await request.post('/tasks', { data: { title: '' } });
    expect(res.status()).toBe(400);
  });

  // ---------------------------
  // User Story 2: Edit/Delete
  // ---------------------------

  test('Edit an existing task title successfully', async ({ request }) => {
    const task = await create(request, unique('Original title'));
    const newTitle = unique('Updated title');
    const res = await updateTask(request, task.id, { title: newTitle });
    expect(res.status()).toBe(200);

    const getRes = await getTask(request, task.id);
    expect(getRes.status()).toBe(200);
    expect((await getRes.json()).title).toBe(newTitle);
  });

  test('Edit rejects whitespace-only task title', async ({ request }) => {
    const title = unique('Original title');
    const task = await create(request, title);
    const res = await updateTask(request, task.id, { title: '   ' });
    expect(res.status()).toBe(400);

    const getRes = await getTask(request, task.id);
    expect(getRes.status()).toBe(200);
    expect((await getRes.json()).title).toBe(title);
  });

  test('Edit a non-existent task returns not found', async ({ request }) => {
    const res = await updateTask(request, 999999999, { title: 'Nope' });
    expect(res.status()).toBe(404);
  });

  test('Delete an existing task successfully', async ({ request }) => {
    const task = await createTask(request, unique('Delete me'));
    const delRes = await deleteTask(request, task.id);
    expect(delRes.status()).toBe(204);

    const getRes = await getTask(request, task.id);
    expect(getRes.status()).toBe(404);
  });

  test('Delete a non-existent task returns not found', async ({ request }) => {
    const res = await deleteTask(request, 999999999);
    expect(res.status()).toBe(404);
  });

  // ---------------------------
  // User Story 3: Search/Filter
  // ---------------------------

  test.describe('Filter/search by keyword + status', () => {
    const cases = [{ status: 'pending' }, { status: 'done' }];

    for (const c of cases) {
      test(`Search for keyword with status="${c.status}"`, async ({ request }) => {
        const keyword = `Write${runId}${c.status}`;
        const pending = await create(request, `${keyword} report`, { status: 'pending' });
        const done = await create(request, `${keyword} tests`, { status: 'done' });
        const other = await create(request, unique('Unrelated'), { status: c.status });

        const res = await searchTasks(request, keyword, c.status);
        expect(res.status()).toBe(200);
        const results: Task[] = await res.json();

        const expected = c.status === 'pending' ? pending : done;
        const excluded = c.status === 'pending' ? done : pending;

        expect(results.map(r => r.id)).toEqual([expected.id]);
        expect(results.map(r => r.id)).not.toContain(excluded.id);
        expect(results.map(r => r.id)).not.toContain(other.id);
        for (const r of results) {
          expect(r.title.toLowerCase()).toContain(keyword.toLowerCase());
          expect(r.status).toBe(c.status);
        }
      });
    }
  });

  test('Search rejects invalid status value', async ({ request }) => {
    const res = await searchTasks(request, 'Write', 'DONEE');
    expect(res.status()).toBe(400);
  });
});
