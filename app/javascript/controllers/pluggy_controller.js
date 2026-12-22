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
// saved like one whose Item ID was typed.
export default class extends Controller {
  static targets = ["itemId", "error"];
  static values = {
    tokenUrl: String,
    openError: String,
    connectError: String,
    language: String,
    includeSandbox: Boolean,
  };

  disconnect() {
    this.launching = null;
    this.widget?.destroy?.();
    this.widget = null;
  }

  // One widget at a time: a click while one is opening or open does nothing.
  async open() {
    if (this.launching) return;

    // A form removed meanwhile, or put back, is no longer in this launch.
    const launch = {};
    this.launching = launch;
    this.saved = false;
    this.showMessage("");

    try {
      const connectToken = await this.fetchToken();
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

  async fetchToken() {
    const form = this.element.closest("form");
    const body = new FormData();
    for (const field of ["client_id", "client_secret", "credentials_from"]) {
      const name = `pluggy_item[${field}]`;
      const value = form.elements.namedItem(name)?.value;
      if (value) body.append(name, value);
    }

    const response = await fetch(this.tokenUrlValue, {
      method: "POST",
      headers: {
        Accept: "application/json",
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')
          ?.content,
      },
      body,
    });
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

  // A bank that approves later, as Caixa does, ends in this error with the
  // item already created. It is saved, so there is something to sync once the
  // bank approves.
  handleError(error) {
    const item = error?.data?.item;
    const pending = [error?.code, item?.executionStatus].includes(
      "USER_AUTHORIZATION_PENDING",
    );
    if (pending && item?.id) {
      this.saveItem(item);
    } else {
      this.fail(error, this.connectErrorValue);
    }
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
