## An invocation-local probe that emits the **served** dashboard page.
##
## It prints `DashboardHtml` from `ironkeeper/service/dashboard`, which is the
## exact constant the HTTP route serves. The probe adds nothing and rewrites
## nothing, so the JavaScript a witness executes is the JavaScript an operator's
## browser receives.

import std/os

import ironkeeper/service/dashboard

stdout.write(DashboardHtml)
