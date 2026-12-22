import { Controller } from "@hotwired/stimulus";

// The hash pins the script to this version, so a changed file is refused.
// For another version: curl -s <src> | openssl dgst -sha384 -binary | base64 -w0
const WIDGET_SRC =
  "https://cdn.pluggy.ai/pluggy-connect/v2.8.2/pluggy-connect.js";
const WIDGET_INTEGRITY =
  "sha384-TiENJGtPLgAoIa1MVo8Euy1JSwDECMBKmbxMFz5b+nMo/A6DdIwvMk1JnYnkM2pv";
const WIDGET_TIMEOUT = 10_000;

// Connects to data-controller="pluggy"
// Opens Pluggy Connect from the form that adds a connection: asks the server
// for a token with the form's credentials, then puts the Item ID the widget
// returns into the form and submits it, so the connection is checked and
// saved like one whose Item ID was typed. In an existing connection's form,
// `reconnect` logs in again to its own item, and then syncs it.
export default class extends Controller {
  static targets = ["itemId", "error"];
  static values = {
    tokenUrl: String,
    openError: String,
    connectError: String,
    syncError: String,
    language: String,
    includeSandbox: Boolean,
    reconnectId: String,
    updateItem: String,
    syncUrl: String,
  };

  disconnect() {
    this.launching = null;
    this.widget?.destroy?.();
    this.widget = null;
  }

  open() {
    return this.launch((form) => {
      const body = new FormData();
      for (const field of ["client_id", "client_secret", "credentials_from"]) {
        const name = `pluggy_item[${field}]`;
        const value = form.elements.namedItem(name)?.value;
        if (value) body.append(name, value);
      }
      return body;
    });
  }

  // A bank that approves later ends in an error too. It is synced, so the
  // connection shows what it is waiting for.
  reconnect() {
    return this.launch(
      () => {
        const body = new FormData();
        body.append("pluggy_item[reconnect]", this.reconnectIdValue);
        return body;
      },
      {
        updateItem: this.updateItemValue,
        onSuccess: () => this.sync(),
        onError: (error) =>
          this.awaitsApproval(error)
            ? this.sync()
            : this.fail(error, this.connectErrorValue),
      },
    );
  }

  // One widget at a time: a click while one is opening or open does nothing.
  async launch(tokenRequest, options = {}) {
    if (this.launching) return;

    // A form removed meanwhile, or put back, is no longer in this launch.
    const launch = {};
    this.launching = launch;
    this.saved = false;
    this.showMessage("");

    try {
      const connectToken = await this.fetchToken(
        tokenRequest(this.element.closest("form")),
      );
      await this.loadWidget();
      if (this.launching !== launch) return;

      this.widget = new PluggyConnect({
        connectToken,
        includeSandbox: this.includeSandboxValue,
        language: this.languageValue,
        theme:
          document.documentElement.getAttribute("data-theme") === "dark"
            ? "dark"
            : "light",
        onSuccess: (data) => this.saveItem(data?.item),
        onError: (error) => this.handleError(error),
        onClose: () => {
          this.launching = null;
        },
        ...options,
      });
      // A modal dialog leaves the rest of the page out of reach, and closes on
      // a click outside its content, so there the widget goes in the form.
      // Rejects when Pluggy does not accept the token.
      await this.widget.init(
        this.element.closest("dialog") ? this.element : undefined,
      );
    } catch (error) {
      if (this.launching !== launch) return;

      this.launching = null;
      this.fail(error, error?.userMessage || this.openErrorValue);
    }
  }

  async fetchToken(body) {
    const response = await this.post(
      this.tokenUrlValue,
      "application/json",
      body,
    );
    // A 422 carries the reason, in the user's language. Any other failure is
    // the server's own page or message.
    const data =
      response.ok || response.status === 422 ? await response.json() : {};
    if (!data.access_token) {
      throw Object.assign(new Error("No connect token"), {
        userMessage: data.error,
      });
    }
    return data.access_token;
  }

  post(url, accept, body) {
    return fetch(url, {
      method: "POST",
      headers: {
        Accept: accept,
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')
          ?.content,
      },
      body,
    });
  }

  loadWidget() {
    if (typeof PluggyConnect !== "undefined") return Promise.resolve();

    return new Promise((resolve, reject) => {
      const script = document.createElement("script");
      const fail = () => {
        script.remove();
        reject(new Error("Pluggy Connect did not load"));
      };
      const timeout = setTimeout(fail, WIDGET_TIMEOUT);
      script.src = WIDGET_SRC;
      script.integrity = WIDGET_INTEGRITY;
      script.crossOrigin = "anonymous";
      script.onload = () => {
        clearTimeout(timeout);
        resolve();
      };
      script.onerror = () => {
        clearTimeout(timeout);
        fail();
      };
      document.head.appendChild(script);
    });
  }

  // The widget can report the same item more than once.
  saveItem(item) {
    if (!item?.id || this.saved) return;

    this.saved = true;
    this.itemIdTarget.value = item.id;
    this.element.closest("form").requestSubmit();
  }

  // The item kept its id, so there is nothing to save. The answer is the
  // panel, now showing the sync.
  async sync() {
    if (this.saved) return;

    this.saved = true;
    try {
      const response = await this.post(
        this.syncUrlValue,
        "text/vnd.turbo-stream.html",
      );
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      Turbo.renderStreamMessage(await response.text());
    } catch (error) {
      this.fail(error, this.syncErrorValue);
    }
  }

  // A bank that approves later, as Caixa does, ends in an error with the item
  // already created. It is saved, so there is something to sync once the bank
  // approves.
  handleError(error) {
    if (this.awaitsApproval(error) && error?.data?.item?.id) {
      this.saveItem(error.data.item);
    } else {
      this.fail(error, this.connectErrorValue);
    }
  }

  awaitsApproval(error) {
    return [error?.code, error?.data?.item?.executionStatus].includes(
      "USER_AUTHORIZATION_PENDING",
    );
  }

  // What the widget or the network says is not in the user's language, and
  // goes to the console.
  fail(error, message) {
    console.error("[pluggy]", error);
    this.showMessage(message);
  }

  showMessage(text) {
    this.errorTarget.textContent = text;
    this.errorTarget.hidden = !text;
  }
}
