-- The app's two database users (decision 0018 D2), made or brought up to date before every
-- deploy's migrations. Run by psql as the superuser, by the one-shot `database-users` service:
-- in compose.yaml on the server, and in the AppHost locally and in tests. Safe to run again.
--
--   fooddrivehq_migrator  owns the module schemas and everything in them; runs --migrate
--   fooddrivehq_app       the app: owns nothing, and holds only what migrations grant it, so
--                         row-level security always applies to it
--
-- Needs MIGRATOR_PASSWORD and APP_PASSWORD in the environment, and
-- psql --single-transaction --set ON_ERROR_STOP=1, so it does all of this or none.

\getenv migrator_password MIGRATOR_PASSWORD
\getenv app_password APP_PASSWORD

-- A new role is no superuser, can't create databases or roles, and can't skip row-level security.
SELECT format('CREATE ROLE %I', name)
FROM unnest(ARRAY['fooddrivehq_migrator', 'fooddrivehq_app']) AS name
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = name)
\gexec

ALTER ROLE fooddrivehq_migrator LOGIN PASSWORD :'migrator_password';
ALTER ROLE fooddrivehq_app LOGIN PASSWORD :'app_password';

-- Postgres lets everyone connect and make temporary tables; only these two may connect here,
-- and only the migrator may create schemas.
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT, CREATE ON DATABASE :"DBNAME" TO fooddrivehq_migrator;
GRANT CONNECT ON DATABASE :"DBNAME" TO fooddrivehq_app;

-- Hand the migrator any module schema, table, view or sequence it doesn't own yet: the ones
-- the app made as the superuser before 0018, and any a restored backup brings back.
-- (Indexes, and sequences that belong to a column, follow their table.)
SELECT format('ALTER SCHEMA %I OWNER TO fooddrivehq_migrator', nspname)
FROM pg_namespace
WHERE nspname !~ '^pg_' AND nspname NOT IN ('information_schema', 'public')
  AND nspowner <> 'fooddrivehq_migrator'::regrole
\gexec

SELECT format('ALTER TABLE %I.%I OWNER TO fooddrivehq_migrator', n.nspname, c.relname)
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname !~ '^pg_' AND n.nspname NOT IN ('information_schema', 'public')
  AND c.relkind IN ('r', 'p', 'v', 'm', 'S')
  AND c.relowner <> 'fooddrivehq_migrator'::regrole
  AND NOT EXISTS (
    SELECT FROM pg_depend d
    WHERE c.relkind = 'S' AND d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype IN ('a', 'i'))
\gexec
