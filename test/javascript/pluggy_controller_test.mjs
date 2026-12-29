import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import vm from "node:vm";

const source = (
  await readFile(
    new URL("../../app/javascript/controllers/pluggy_controller.js", import.meta.url),
    "utf8",
  )
)
  .replace(/^import .*;\n/m, "")
  .replace("export default class extends Controller", "globalThis.PluggyController = class extends Controller");

const settled = () => new Promise((resolve) => setImmediate(resolve));

// The form's controller, with a stand-in widget. The token request answers
// when the test calls `answer`.
function setup({ body = { access_token: "token" }, status = 200 } = {}) {
  const widgets = [];
  const requests = [];
  const submitted = [];
  const rendered = [];
  const fields = { "pluggy_item[client_id]": { value: "c" }, "pluggy_item[client_secret]": { value: "s" }, "pluggy_item[credentials_from]": { value: "" } };

  const context = vm.createContext({
    Controller: class {},
    PluggyConnect: class {
      constructor(options) {
        this.options = options;
        widgets.push(this);
      }
      async init(container) {
        this.container = container;
      }
      destroy() {
        this.destroyed = true;
      }
    },
    fetch: (url, options) =>
      new Promise((resolve) => {
        requests.push({
          url,
          sent: options.body?.sent,
          answer: () => resolve({ ok: status === 200, status, json: async () => body, text: async () => "<turbo-stream>" }),
        });
      }),
    console: { error() {} },
    Turbo: { renderStreamMessage: (html) => rendered.push(html) },
    document: { querySelector: () => null, documentElement: { getAttribute: () => "dark" } },
    FormData: class {
      sent = {};
      append(name, value) {
        this.sent[name] = value;
      }
    },
  });
  vm.runInContext(source, context);

  const instance = new context.PluggyController();
  Object.assign(instance, {
    element: { closest: (selector) => selector === "dialog" ? {} : ({ elements: { namedItem: (name) => fields[name] }, requestSubmit: () => submitted.push(instance.itemIdTarget.value) }) },
    tokenUrlValue: "/pluggy_items/connect_token",
    openErrorValue: "Could not open",
    connectErrorValue: "Not connected",
    languageValue: "en",
    includeSandboxValue: false,
    itemIdTarget: { value: "" },
    errorTarget: { textContent: "", hidden: true },
  });

  const answer = async () => {
    requests.shift().answer();
    await settled();
  };
  return { instance, widgets, requests, submitted, rendered, answer };
}

test("the widget opens with a token for the form's credentials, and its item is submitted once", async () => {
  const { instance, widgets, requests, submitted, answer } = setup();

  instance.open();
  assert.deepEqual({ ...requests[0].sent }, { "pluggy_item[client_id]": "c", "pluggy_item[client_secret]": "s" });
  await answer();
  assert.deepEqual([widgets[0].options.connectToken, widgets[0].options.language, widgets[0].options.theme], ["token", "en", "dark"]);
  assert.equal(widgets[0].container, instance.element, "a modal dialog hides whatever is outside it");

  widgets[0].options.onSuccess({ item: { id: "item-1" } });
  widgets[0].options.onSuccess({ item: { id: "item-1" } });
  assert.deepEqual(submitted, ["item-1"]);
});

test("one widget at a time, until it closes", async () => {
  const { instance, widgets, requests, answer } = setup();

  instance.open();
  instance.open();
  assert.equal(requests.length, 1);
  await answer();
  instance.open();
  assert.equal(requests.length, 0);

  widgets[0].options.onClose();
  instance.open();
  assert.equal(requests.length, 1);
});

test("a refused token shows the server's message and can be tried again", async () => {
  const { instance, widgets, requests, answer } = setup({ status: 422, body: { error: "Enter the secret" } });

  instance.open();
  await answer();
  assert.equal(widgets.length, 0);
  assert.equal(instance.errorTarget.textContent, "Enter the secret");
  assert.equal(instance.errorTarget.hidden, false);

  instance.open();
  assert.equal(requests.length, 1);
  assert.equal(instance.errorTarget.hidden, true);
});

test("a server that fails says nothing the user can use, so the form does", async () => {
  const { instance, answer } = setup({ status: 500, body: { error: "Internal Server Error" } });

  instance.open();
  await answer();
  assert.equal(instance.errorTarget.textContent, "Could not open");
});

test("a form removed while the token is on its way opens nothing", async () => {
  const { instance, widgets, answer } = setup();

  instance.open();
  instance.disconnect();
  // Put back and clicked again before the first answer.
  instance.open();
  await answer();
  assert.equal(widgets.length, 0);
  await answer();
  assert.equal(widgets.length, 1);
});

test("a bank that approves later still has its item saved; another error saves nothing", async () => {
  const { instance, widgets, submitted, answer } = setup();
  instance.open();
  await answer();

  widgets[0].options.onError({ message: "Invalid credentials", data: { item: { id: "item-x" } } });
  assert.deepEqual(submitted, []);
  assert.equal(instance.errorTarget.textContent, "Not connected");

  widgets[0].options.onError({ code: "USER_AUTHORIZATION_PENDING", data: { item: { id: "item-caixa" } } });
  assert.deepEqual(submitted, ["item-caixa"]);
});

test("reconnecting opens the connection's own item, then syncs it and shows the panel", async () => {
  const { instance, widgets, requests, submitted, rendered, answer } = setup();
  Object.assign(instance, { reconnectIdValue: "connection-1", updateItemValue: "item-1", syncUrlValue: "/sync" });

  instance.reconnect();
  assert.deepEqual({ ...requests[0].sent }, { "pluggy_item[reconnect]": "connection-1" });
  await answer();
  assert.equal(widgets[0].options.updateItem, "item-1");

  widgets[0].options.onSuccess({ item: { id: "item-1" } });
  widgets[0].options.onSuccess({ item: { id: "item-1" } });
  assert.equal(requests.length, 1);
  assert.equal(requests[0].url, "/sync");
  await answer();
  assert.deepEqual(rendered, ["<turbo-stream>"]);
  assert.deepEqual(submitted, []);
});

test("a bank that approves the reconnection later is synced, and another error is shown", async () => {
  const { instance, widgets, requests, answer } = setup();
  Object.assign(instance, { reconnectIdValue: "connection-1", updateItemValue: "item-1", syncUrlValue: "/sync" });
  instance.reconnect();
  await answer();

  widgets[0].options.onError({ message: "Invalid credentials" });
  assert.equal(requests.length, 0);
  assert.equal(instance.errorTarget.textContent, "Not connected");

  widgets[0].options.onError({ data: { item: { id: "item-1", executionStatus: "USER_AUTHORIZATION_PENDING" } } });
  assert.equal(requests[0].url, "/sync");
});
