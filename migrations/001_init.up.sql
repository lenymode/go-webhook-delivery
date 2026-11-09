CREATE TABLE IF NOT EXISTS events (
  id uuid PRIMARY KEY, event_type text NOT NULL, payload jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS deliveries (
  id uuid PRIMARY KEY, event_id uuid NOT NULL REFERENCES events(id), destination_url text NOT NULL,
  status text NOT NULL CHECK (status IN ('pending','in_progress','succeeded','failed')),
  attempt_count integer NOT NULL DEFAULT 0, next_attempt_at timestamptz,
  failure_reason text, claimed_until timestamptz, claim_token uuid,
  replay_of uuid REFERENCES deliveries(id), replay_key text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (replay_of, replay_key)
);
CREATE INDEX IF NOT EXISTS deliveries_due_idx ON deliveries (next_attempt_at) WHERE status IN ('pending','in_progress');
CREATE TABLE IF NOT EXISTS attempts (
  id uuid PRIMARY KEY, delivery_id uuid NOT NULL REFERENCES deliveries(id), attempt_number integer NOT NULL,
  outcome text NOT NULL CHECK (outcome IN ('in_progress','succeeded','retryable','terminal','interrupted_unknown')),
  http_status integer, error_kind text, error_message text,
  started_at timestamptz NOT NULL DEFAULT now(), finished_at timestamptz,
  UNIQUE(delivery_id, attempt_number)
);
CREATE TABLE IF NOT EXISTS receiver_events (
  event_id uuid PRIMARY KEY, received_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS shipments (
  id uuid PRIMARY KEY, event_id uuid NOT NULL UNIQUE REFERENCES receiver_events(event_id),
  order_id text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS receiver_requests (
  id bigserial PRIMARY KEY, event_id uuid, duplicate boolean NOT NULL, received_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS receiver_control (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton), mode text NOT NULL DEFAULT 'normal',
  delay_once_consumed boolean NOT NULL DEFAULT false
);
INSERT INTO receiver_control(singleton, mode) VALUES (true, 'normal') ON CONFLICT DO NOTHING;
