import logging
import os
import socket
import time
from concurrent.futures import ThreadPoolExecutor

import requests
from flask import Flask, jsonify, request

APP_MODE = os.getenv("APP_MODE", "server").lower()
APP_VERSION = os.getenv("APP_VERSION", "2.0")
MAX_COMPUTE_SECONDS = 15.0

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("homework")

app = Flask(__name__)


def is_prime(n):
    if n < 2:
        return False
    if n % 2 == 0:
        return n == 2
    i = 3
    while i * i <= n:
        if n % i == 0:
            return False
        i += 2
    return True


@app.route("/api/message")
def message():
    return jsonify({"message": "Hello from Python! (version 2.0)", "application": "Kubernetes homework"})


@app.route("/api/info")
def info():
    return jsonify({"hostname": socket.gethostname(), "version": APP_VERSION})


@app.route("/api/compute")
def compute():
    try:
        seconds = float(request.args.get("seconds", 5))
    except ValueError:
        seconds = 5.0
    seconds = max(0.0, min(seconds, MAX_COMPUTE_SECONDS))

    start = time.time()
    n, primes = 2, 0
    while time.time() - start < seconds:
        if is_prime(n):
            primes += 1
        n += 1
    return jsonify({
        "hostname": socket.gethostname(),
        "execution_time": round(time.time() - start, 2),
        "calculation": "prime numbers",
        "result": primes,
    })


@app.route("/health")
def health():
    return jsonify({"status": "ok"}), 200


def run_load_generator():
    # Minden értéket a ConfigMap ad át környezeti változóként (envFrom).
    # Nincs beégetett alapérték: ha valamelyik hiányzik, a Pod hibával leáll.
    backend_url = os.environ["BACKEND_URL"].rstrip("/")
    interval = float(os.environ["REQUEST_INTERVAL"])
    duration = float(os.environ["COMPUTE_DURATION"])
    concurrency = int(os.environ["CONCURRENT_REQUESTS"])
    log.info("Load generator start: url=%s interval=%s duration=%s concurrency=%s",
             backend_url, interval, duration, concurrency)

    def one_request(idx):
        try:
            r = requests.get(f"{backend_url}/api/compute",
                             params={"seconds": duration}, timeout=duration + 30)
            data = r.json()
            log.info("req %d: status=%s host=%s exec=%ss",
                     idx, r.status_code, data.get("hostname"), data.get("execution_time"))
        except Exception as exc:
            log.error("req %d failed: %s", idx, exc)

    with ThreadPoolExecutor(max_workers=concurrency) as pool:
        while True:
            futures = [pool.submit(one_request, i) for i in range(concurrency)]
            for f in futures:
                f.result()
            time.sleep(interval)


if __name__ == "__main__":
    if APP_MODE == "load-generator":
        run_load_generator()
    else:
        app.run(host="0.0.0.0", port=5000, threaded=True)