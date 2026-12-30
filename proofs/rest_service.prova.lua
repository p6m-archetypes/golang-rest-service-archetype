--- Render-verification suite for the Go REST service archetype: each persistence variant lays out
--- correctly and is fully rendered, the hollow (None) rendering stays hollow, and every resource
--- library renders code that compiles.
---
--- Every rendering comes from `p6m.spec{}` + `p6m.render` — the shape harness — so the paths this
--- file expects are BUILT from the same identity the archetype was answered with, never spelled by
--- hand. A hand-spelled path list is how a scaffold file outlived the entity it was named for.
---
--- The BEHAVIORAL bar — CRUD through the production image, the platform env contract, health/
--- metrics/structured logs, both name shapes — lives in proofs/standards.prova.lua, which also owns
--- S10 CI parity. No host toolchain is invoked here (S8b).

local p6m = require("p6m")

local function spec_for(persistence)
  return p6m.spec{
    language = "golang", shape = "full", transport = "rest",
    project = "example-service", entity = "example", solution = "acme-platform",
    persistence = persistence, registry = "ghcr.io/acme",
  }
end

-- Go renders flat inside the project directory; the persistence libraries add a driver file named
-- for the backend plus the shared migration pair.
local BASE = {
  "go.mod",
  "Makefile",
  "Tiltfile",
  ".dockerignore",
  "cmd/server/main.go",
  "internal/config/config.go",
  "internal/handler/handler.go",
  "internal/repository/repository.go",
  "internal/telemetry/telemetry.go",
  ".platform/docker/local/Dockerfile",
  ".platform/docker/prd/Dockerfile",
}

local MIGRATIONS = {
  "migrations/000001_baseline.up.sql",
  "migrations/000001_baseline.down.sql",
}

local DRIVER = {
  PostgreSQL = "internal/persistence/postgres.go",
  MySQL      = "internal/persistence/mysql.go",
}

local function concat(...)
  local out = {}
  for _, list in ipairs({ ... }) do
    for _, x in ipairs(list) do out[#out + 1] = x end
  end
  return out
end

for _, persistence in ipairs({ "PostgreSQL", "MySQL" }) do
  local s = spec_for(persistence)

  archetect.verify{
    name = s.label,
    source = ".",
    answers = s.answers,
    project_dir = s.project_dir,
    expected_files = concat(BASE, MIGRATIONS, { DRIVER[persistence] }),
    yaml_globs = { ".platform/kubernetes/**/*.yaml" },
  }
end

-- The hollow rendering stays hollow: no persistence driver, no migrations.
local none = spec_for("None")
local none_project = p6m.render(none)

archetect.verify(none_project, {
  name = none.label,
  project_dir = none.project_dir,
  expected_files = BASE,
  absent_files = concat(MIGRATIONS, { DRIVER.PostgreSQL, DRIVER.MySQL }),
  yaml_globs = { ".platform/kubernetes/**/*.yaml" },
})

-- Containerized compile proof for the hollow variant (S8b): the persistence variants compile
-- inside the standards SUT image builds; None never boots there, so prove it compiles by building
-- its production image — build success IS the compile check, no boot needed.
prova.group(none.label .. ":image", { requires = { "docker" } }, function(g)
  g:test("production image builds from a clean render", function(t)
    local root = t:use(none_project):dir(none.project_dir)
    local image = docker.build{
      context = root.path,
      dockerfile = ".platform/docker/prd/Dockerfile",
    }
    t:expect(image, "built image"):never():is_nil()
  end)
end)

-- Every resource library, compiled (S8b). The persistence variants above boot in the standards SUT,
-- but cache, messaging and object storage are never selected there, so nothing else proves that
-- golang-resource-{redis,kafka,pulsar,s3,azure-blob} render code that compiles against the modules
-- go.mod pulls in. Kafka and Pulsar are alternatives, so two renders cover all seven libraries:
-- each selects every resource it can, and its production image build is the compile check.
-- Distinct project names keep their render fixtures apart (the label names the dir).
local FULL_RESOURCES = {
  { project = "kafka-service",  persistence = "PostgreSQL", messaging = "Kafka",  access = "produce",
    messaging_files = { "internal/messaging/kafka.go", "internal/messaging/scram.go" } },
  { project = "pulsar-service", persistence = "MySQL",      messaging = "Pulsar", access = "consume",
    messaging_files = { "internal/messaging/pulsar.go" } },
}
for _, v in ipairs(FULL_RESOURCES) do
  local s = p6m.spec{
    language = "golang", shape = "full", transport = "rest",
    project = v.project, entity = "example", solution = "acme-platform",
    persistence = v.persistence, cache = "Redis", messaging = v.messaging,
    messaging_access = v.access, registry = "ghcr.io/acme",
    answers = { object_storage = { "S3", "Azure Blob" } }, required = {},
  }
  local project = p6m.render(s)

  archetect.verify(project, {
    name = s.label .. ":resources",
    project_dir = s.project_dir,
    expected_files = concat({
      DRIVER[v.persistence],
      "internal/cache/redis.go",
      "internal/config/s3.go",
      "internal/storage/s3.go",
      "internal/config/azure_blob.go",
      "internal/storage/azure_blob.go",
    }, v.messaging_files),
  })

  prova.group(s.label .. ":resources-image", { requires = { "docker" } }, function(g)
    g:test("production image builds with " .. v.persistence .. ", Redis, " .. v.messaging
      .. ", S3 and Azure Blob", function(t)
      local root = t:use(project):dir(s.project_dir)
      local image = docker.build{
        context = root.path,
        dockerfile = ".platform/docker/prd/Dockerfile",
      }
      t:expect(image, "built image"):never():is_nil()
    end)
  end)
end
