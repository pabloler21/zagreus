import type {
  Analysis,
  Exercise,
  HistoryItem,
  Id,
  LoadResult,
  Points,
  Profile,
  Ranks,
  Session,
} from "./types.ts";

const env = import.meta.env as ImportMetaEnv | undefined; // undefined under node --test
const BASE: string = env?.PUBLIC_API_URL ?? "";

const OFFLINE =
  "No pudimos conectar con el servidor. Revisá tu conexión y probá de nuevo.";
const BROKEN = "El servidor no pudo responder. Probá de nuevo en un momento.";

/** status 0 means the request never got an answer. */
export class ApiError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string, message: string) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
  }
}

async function request(
  method: string,
  path: string,
  body?: unknown,
  signal?: AbortSignal,
): Promise<Response> {
  let response: Response;
  try {
    response = await fetch(BASE + path, {
      method,
      credentials: "include",
      signal,
      ...(body !== undefined && {
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      }),
    });
  } catch (error) {
    if (signal?.aborted) throw error;
    throw new ApiError(0, "network", OFFLINE);
  }
  if (!response.ok) {
    const data = await response.json().catch(() => null);
    throw new ApiError(
      response.status,
      data?.error?.code ?? "server",
      data?.error?.message ?? BROKEN,
    );
  }
  return response;
}

async function json<T>(...args: Parameters<typeof request>): Promise<T> {
  const response = await request(...args);
  try {
    return (await response.json()) as T;
  } catch (error) {
    if (args[3]?.aborted) throw error;
    throw new ApiError(response.status, "server", BROKEN);
  }
}

async function send(...args: Parameters<typeof request>): Promise<void> {
  await request(...args);
}

export const health = (signal?: AbortSignal) =>
  json<{ ok: boolean }>("GET", "/api/health", undefined, signal);

export const getSession = (signal?: AbortSignal) =>
  json<Session>("GET", "/api/session", undefined, signal);

export const acceptTerms = (version: string, signal?: AbortSignal) =>
  send("POST", "/api/terms", { version }, signal);

export const getExercises = (signal?: AbortSignal) =>
  json<Exercise[]>("GET", "/api/exercises", undefined, signal);

export const createAnalysis = (
  points: Points,
  exercise: string | null,
  signal?: AbortSignal,
) => json<Analysis>("POST", "/api/analyses", { points, exercise }, signal);

export const getHistory = (signal?: AbortSignal) =>
  json<HistoryItem[]>("GET", "/api/history", undefined, signal);

export const deleteHistory = (id: Id, signal?: AbortSignal) =>
  send("DELETE", `/api/history/${encodeURIComponent(id)}`, undefined, signal);

export const requestEmailLink = (email: string, signal?: AbortSignal) =>
  send("POST", "/api/auth/email", { email }, signal);

export const verifyEmail = (token: string, signal?: AbortSignal) =>
  send("POST", "/api/auth/email/verify", { token }, signal);

/** A page navigation, not a fetch: use it as a link href. */
export const googleLoginUrl = () => `${BASE}/api/auth/google`;

export const logout = (signal?: AbortSignal) =>
  send("POST", "/api/auth/logout", undefined, signal);

export const exportAccount = async (signal?: AbortSignal): Promise<Blob> =>
  (await request("GET", "/api/account/export", undefined, signal)).blob();

export const deleteAccount = (signal?: AbortSignal) =>
  send("DELETE", "/api/account", undefined, signal);

export const getProfile = (signal?: AbortSignal) =>
  json<Profile>("GET", "/api/profile", undefined, signal);

/** Replaces the whole profile. All null deletes it. */
export const saveProfile = (profile: Profile, signal?: AbortSignal) =>
  send("POST", "/api/profile", profile, signal);

/** The kilos of a saved set. Null removes them. */
export const saveLoad = (
  id: Id,
  load_kg: number | null,
  signal?: AbortSignal,
) =>
  json<LoadResult>(
    "POST",
    `/api/history/${encodeURIComponent(id)}/load`,
    { load_kg },
    signal,
  );

export const getRanks = (signal?: AbortSignal) =>
  json<Ranks>("GET", "/api/ranks", undefined, signal);
