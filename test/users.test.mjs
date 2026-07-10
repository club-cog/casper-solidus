import test from "node:test";
import assert from "node:assert/strict";

import { getUserNames } from "../lib/users.mjs";

test("returns the list of user names", () => {
  assert.deepEqual(
    getUserNames([{ name: "Ada" }, { name: "Lin" }]),
    ["Ada", "Lin"]
  );
});

test("handles an empty API response (undefined users)", () => {
  assert.deepEqual(getUserNames(undefined), []);
});
