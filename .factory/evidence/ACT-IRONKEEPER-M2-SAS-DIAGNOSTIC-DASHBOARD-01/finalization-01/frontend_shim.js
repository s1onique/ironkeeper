/* A minimal DOM for executing the **served** dashboard script.
 *
 * The shim implements only the surface the served script uses, so the script
 * under test is the production script, not a reimplementation of it. The DOM is
 * a tree of Node objects; `document.getElementById` resolves against a registry
 * that is populated when a node's `id` is assigned, exactly as a browser does.
 *
 * The promise shim is synchronous on purpose: every route a witness serves is
 * already resolved, so a callback runs in the order the code would branch, and a
 * witness reads the result without depending on a microtask flush. The
 * branching logic under test is unchanged.
 */
(function () {
  "use strict";
  var registry = {};

  function Node(tag) {
    this.tagName = String(tag || "div").toUpperCase();
    this.childNodes = [];
    this.children = this.childNodes;
    this.attributes = {};
    this.style = {};
    this.open = false;
    this._text = "";
    this._classes = [];
    var self = this;
    this.classList = {
      add: function (name) {
        if (self._classes.indexOf(name) < 0) { self._classes.push(name); }
      },
      remove: function (name) {
        var at = self._classes.indexOf(name);
        if (at >= 0) { self._classes.splice(at, 1); }
      },
      contains: function (name) { return self._classes.indexOf(name) >= 0; }
    };
  }

  Object.defineProperty(Node.prototype, "className", {
    get: function () { return this._classes.join(" "); },
    set: function (value) {
      this._classes = String(value === undefined || value === null ? "" : value)
        .split(/\s+/).filter(function (part) { return part.length > 0; });
    }
  });

  Object.defineProperty(Node.prototype, "id", {
    get: function () { return this.attributes.id || ""; },
    set: function (value) {
      this.attributes.id = String(value);
      registry[this.attributes.id] = this;
    }
  });

  Object.defineProperty(Node.prototype, "textContent", {
    get: function () {
      if (this.childNodes.length === 0) { return this._text; }
      var parts = [];
      for (var i = 0; i < this.childNodes.length; i += 1) {
        parts.push(this.childNodes[i].textContent);
      }
      return parts.join("");
    },
    set: function (value) {
      this.childNodes.length = 0;
      this._text = String(value === undefined || value === null ? "" : value);
    }
  });


  Node.prototype.appendChild = function (child) {
    this.childNodes.push(child);
    child.parentNode = this;
    if (child.attributes && child.attributes.id) {
      registry[child.attributes.id] = child;
    }
    return child;
  };

  Node.prototype.setAttribute = function (name, value) {
    this.attributes[name] = String(value);
    if (name === "id") { registry[String(value)] = this; }
  };

  Node.prototype.getAttribute = function (name) {
    if (!Object.prototype.hasOwnProperty.call(this.attributes, name)) {
      return null;
    }
    return this.attributes[name];
  };

  Node.prototype.addEventListener = function (type, handler) {
    this._listeners = this._listeners || {};
    if (!this._listeners[type]) { this._listeners[type] = []; }
    this._listeners[type].push(handler);
  };

  Node.prototype.__fire = function (type) {
    var bucket = (this._listeners || {})[type] || [];
    for (var i = 0; i < bucket.length; i += 1) {
      bucket[i].call(this, { type: type, target: this,
                             preventDefault: function () {} });
    }
  };

  Node.prototype.__matches = function (selector) {
    if (selector.charAt(0) === ".") {
      return this.classList.contains(selector.slice(1));
    }
    if (selector.charAt(0) === "#") {
      return this.id === selector.slice(1);
    }
    return this.tagName === selector.toUpperCase();
  };

  Node.prototype.querySelectorAll = function (selector) {
    var found = [];
    function walk(node) {
      for (var i = 0; i < node.childNodes.length; i += 1) {
        var child = node.childNodes[i];
        if (child.__matches(selector)) { found.push(child); }
        walk(child);
      }
    }
    walk(this);
    return found;
  };

  Node.prototype.querySelector = function (selector) {
    var all = this.querySelectorAll(selector);
    return all.length > 0 ? all[0] : null;
  };

  Node.prototype.focus = function () {
    globalThis.document.activeElement = this;
  };

  var body = new Node("body");
  globalThis.__body = body;

  globalThis.document = {
    body: body,
    activeElement: null,
    createElement: function (tag) { return new Node(tag); },
    getElementById: function (id) {
      return Object.prototype.hasOwnProperty.call(registry, id)
        ? registry[id] : null;
    },
    querySelector: function (selector) { return body.querySelector(selector); },
    querySelectorAll: function (selector) {
      return body.querySelectorAll(selector);
    }
  };

  globalThis.__opened = [];
  globalThis.window = {
    open: function (url) { globalThis.__opened.push(String(url)); }
  };
  /* ---- timers -------------------------------------------------------------
   * The dashboard arms a watchdog and a periodic refresh. Neither may fire on
   * its own here: a witness drives the refresh explicitly, so the interval it
   * observes is a number of refreshes rather than a wall-clock wait.
   */
  var timers = {};
  var nextTimer = 1;
  globalThis.setTimeout = function (fn) {
    var id = nextTimer;
    nextTimer += 1;
    timers[id] = fn;
    return id;
  };
  globalThis.clearTimeout = function (id) { delete timers[id]; };
  globalThis.__intervals = [];
  globalThis.setInterval = function (fn, ms) {
    globalThis.__intervals.push({ fn: fn, ms: ms });
    return nextTimer;
  };
  globalThis.clearInterval = function () {};
  globalThis.__fireTimers = function () {
    var ids = Object.keys(timers);
    for (var i = 0; i < ids.length; i += 1) {
      var fn = timers[ids[i]];
      delete timers[ids[i]];
      fn();
    }
  };
  globalThis.__pendingTimers = function () { return Object.keys(timers).length; };

  /* ---- promises -----------------------------------------------------------
   * A resolved promise runs its continuation immediately, so a witness reads a
   * result without a microtask flush. A **pending** promise keeps its
   * continuations, so a witness can deliver two answers out of order and
   * observe which one the code applies. Both paths execute the served script's
   * own branching; only the scheduling differs from a browser.
   */
  function P(state, value) {
    this.state = state;
    this.value = value;
    this.waiting = [];
  }
  function resolveP(value) {
    return value instanceof P ? value : new P("fulfilled", value);
  }
  function adoptP(child, out) {
    if (!(out instanceof P)) {
      child.__settleWith("fulfilled", out);
      return;
    }
    if (out.state === "pending") {
      out.waiting.push({ adopt: child });
      return;
    }
    child.__settleWith(out.state, out.value);
  }
  P.prototype.__dispatch = function (link) {
    if (link.adopt) {
      link.adopt.__settleWith(this.state, this.value);
      return;
    }
    var handler = this.state === "fulfilled" ? link.onFulfilled
                                             : link.onRejected;
    if (typeof handler !== "function") {
      link.child.__settleWith(this.state, this.value);
      return;
    }
    try { adoptP(link.child, handler(this.value)); }
    catch (error) { link.child.__settleWith("rejected", error); }
  };
  P.prototype.then = function (onFulfilled, onRejected) {
    var link = { onFulfilled: onFulfilled, onRejected: onRejected,
                 child: new P("pending", null) };
    if (this.state === "pending") { this.waiting.push(link); }
    else { this.__dispatch(link); }
    return link.child;
  };
  P.prototype.catch = function (onRejected) { return this.then(null, onRejected); };
  P.prototype.__settleWith = function (state, value) {
    this.state = state;
    this.value = value;
    var waiting = this.waiting;
    this.waiting = [];
    for (var i = 0; i < waiting.length; i += 1) {
      this.__dispatch(waiting[i]);
    }
  };
  P.resolve = resolveP;
  P.reject = function (error) { return new P("rejected", error); };
  P.all = function (list) {
    var out = [];
    for (var i = 0; i < list.length; i += 1) {
      var item = resolveP(list[i]);
      if (item.state !== "fulfilled") { return item; }
      out.push(item.value);
    }
    return new P("fulfilled", out);
  };
  globalThis.Promise = P;


  /* ---- routes -------------------------------------------------------------
   * A witness installs the documents the service would serve and reads the
   * request log, so it can assert how many times an immutable document was
   * actually fetched.
   */
  globalThis.__routes = {};
  globalThis.__requests = [];
  globalThis.__deferred = false;
  globalThis.__pendingResponses = {};

  globalThis.fetch = function (url) {
    var key = String(url);
    globalThis.__requests.push(key);
    if (globalThis.__deferred) {
      var promise = new P("pending", null);
      promise.__settle = function (document_) {
        promise.__settleWith("fulfilled", {
          ok: true, status: 200,
          json: function () { return resolveP(document_); } });
      };
      promise.__fail = function (error) {
        promise.__settleWith("rejected", error);
      };
      globalThis.__pendingResponses[key] = promise;
      return promise;
    }
    if (!Object.prototype.hasOwnProperty.call(globalThis.__routes, key)) {
      return new P("rejected", new Error("no route serves " + key));
    }
    var document_ = globalThis.__routes[key];
    return new P("fulfilled", { ok: true, status: 200,
                               json: function () { return resolveP(document_); } });
  };

  /* ---- the static skeleton the served page ships ------------------------- */
  var staticIds = ["status-pill", "stamp", "jobs-pill", "fleet", "devices",
                   "inventory-pill", "inventory-note", "operations-note",
                   "recent-jobs", "recent-note", "active-jobs", "history",
                   "history-summary", "history-jobs", "detail",
                   "interpretation"];
  for (var i = 0; i < staticIds.length; i += 1) {
    var node = new Node("div");
    node.id = staticIds[i];
    body.appendChild(node);
  }
  var filters = new Node("div");
  filters.id = "filters";
  var filterSpec = [["transport", "all"], ["transport", "sas"],
                    ["transport", "sata"], ["transport", "nvme"],
                    ["transport", "other"], ["evidence", "all"],
                    ["evidence", "attention"], ["evidence", "assessed"],
                    ["evidence", "unassessed"]];
  for (var j = 0; j < filterSpec.length; j += 1) {
    var chip = new Node("button");
    chip.className = "chip";
    chip.setAttribute("data-filter", filterSpec[j][0]);
    chip.setAttribute("data-value", filterSpec[j][1]);
    filters.appendChild(chip);
  }
  body.appendChild(filters);
})();

