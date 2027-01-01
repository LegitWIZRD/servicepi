#!/usr/bin/env python3
"""
ServicePi IoT API Service
Provides REST API for IoT device management and sensor data
"""

import os
import json
import secrets
import configparser
import concurrent.futures
from datetime import datetime
from pathlib import Path
from flask import Flask, jsonify, request
from flask_wtf.csrf import CSRFProtect
from flask_cors import CORS
import requests
import traceback
try:
    import settings_store as _settings_store
except ImportError:
    import importlib.util as _ilu
    _spec = _ilu.spec_from_file_location('settings_store', Path(__file__).resolve().with_name('settings_store.py'))
    _settings_store = _ilu.module_from_spec(_spec); _spec.loader.exec_module(_settings_store)
app = Flask(__name__)

# Configure CSRF protection
# Use a secret key from environment or generate a random one
app.config['SECRET_KEY'] = os.environ.get('SECRET_KEY', os.urandom(32).hex())
# Disable CSRF for API endpoints since they're accessed via proxy and may use tokens
app.config['WTF_CSRF_ENABLED'] = False  # Will be enabled selectively
app.config['WTF_CSRF_CHECK_DEFAULT'] = False

csrf = CSRFProtect(app)

# Configure CORS to allow requests from the web dashboard and other services.
# Browser requests from the dashboard are proxied through Nginx (same-origin),
# so CORS is not required for normal dashboard use.  The wildcard default
# ensures direct API access (e.g. curl, automation tools, or other services)
# works without additional configuration.  Set the CORS_ORIGINS environment
# variable to a comma-separated list of explicit origins for tighter security
# (e.g. "http://raspberrypi.local,http://192.168.1.100").
_cors_origins_env = os.getenv('CORS_ORIGINS', 'http://localhost,http://localhost:80,http://127.0.0.1,http://127.0.0.1:80')
allowed_origins = _cors_origins_env if _cors_origins_env == '*' else _cors_origins_env.split(',')
CORS(app, resources={
    r"/api/*": {
        "origins": allowed_origins,
        "methods": ["GET", "POST", "PUT", "DELETE", "OPTIONS"],
        "allow_headers": ["Content-Type", "Authorization", "X-Requested-With"],
        "supports_credentials": allowed_origins != '*'
    }
})

# Load configuration
config = configparser.ConfigParser()
config.read('/app/config/config.ini')

# Service configuration
API_PORT = int(os.getenv('API_PORT', config.get('network', 'api_port', fallback='8080')))
SERVICE_NAME = config.get('general', 'service_name', fallback='ServicePi IoT')
LOG_LEVEL = 'info'
UPDATE_INTERVAL = 30
SENSOR_PINS = {'temperature_pin': 4, 'humidity_pin': 17, 'motion_pin': 18}
try:
    _stored = _settings_store.load()
    if _stored.get('service_name'):
        SERVICE_NAME = _stored['service_name']
    if _stored.get('log_level') in ('debug', 'info', 'warning', 'error'):
        LOG_LEVEL = _stored['log_level']
    if isinstance(_stored.get('update_interval'), int):
        UPDATE_INTERVAL = _stored['update_interval']
    for _pin in SENSOR_PINS:
        if isinstance(_stored.get(_pin), int):
            SENSOR_PINS[_pin] = _stored[_pin]
except Exception:
    app.logger.exception('Ignoring unreadable settings.json')

# In-memory storage for demo (replace with database in production)
sensor_data = []
device_status = {
    'temperature_sensor': {'status': 'online', 'last_reading': 22.5, 'unit': '°C'},
    'humidity_sensor': {'status': 'online', 'last_reading': 65.2, 'unit': '%'},
    'motion_sensor': {'status': 'online', 'last_reading': False, 'unit': 'boolean'}
}

def _require_write_auth():
    """Mutating endpoints: require ADMIN_TOKEN when one is configured.
    If ADMIN_TOKEN is unset, writes stay open for local/LAN demo use;
    set ADMIN_TOKEN to close them."""
    admin_token = os.getenv('ADMIN_TOKEN', '')
    if not admin_token:
        return True, None
    auth_header = request.headers.get('Authorization', '')
    if not auth_header.startswith('Bearer ') or not secrets.compare_digest(auth_header[7:], admin_token):
        return False, (jsonify({'error': 'Unauthorized', 'message': 'Bearer ADMIN_TOKEN required for this operation.'}), 401)
    return True, None


@app.route('/', methods=['GET'])
def root():
    """API root endpoint"""
    return jsonify({
        'service': SERVICE_NAME,
        'version': '1.0.0',
        'timestamp': datetime.utcnow().isoformat(),
        'endpoints': [
            '/health',
            '/api/sensors',
            '/api/sensors/data',
            '/api/devices',
            '/api/system/info',
            '/api/system/update',
            '/api/services/status', '/api/system/metrics', '/api/settings', '/api/settings/export'
        ]
    })

@app.route('/health', methods=['GET'])
def health_check():
    """Health check endpoint"""
    return jsonify({
        'status': 'healthy',
        'service': SERVICE_NAME,
        'timestamp': datetime.utcnow().isoformat()
    })

@app.route('/api/sensors', methods=['GET'])
def get_sensors():
    """Get all sensor information"""
    return jsonify({
        'sensors': device_status,
        'timestamp': datetime.utcnow().isoformat()
    })

@app.route('/api/sensors/data', methods=['GET', 'POST'])
def sensor_data_endpoint():
    """Get or post sensor data"""
    if request.method == 'GET':
        # Return recent sensor data
        return jsonify({
            'data': sensor_data[-100:],  # Last 100 readings
            'count': len(sensor_data),
            'timestamp': datetime.utcnow().isoformat()
        })
    
    elif request.method == 'POST':
        _ok, _err = _require_write_auth()
        if not _ok:
            return _err
        # Add new sensor reading
        data = request.get_json()
        if not data:
            return jsonify({'error': 'No data provided'}), 400
        
        # Add timestamp if not provided
        if 'timestamp' not in data:
            data['timestamp'] = datetime.utcnow().isoformat()
        
        sensor_data.append(data)
        
        # Update device status if applicable
        if 'sensor_type' in data and data['sensor_type'] in device_status:
            device_status[data['sensor_type']]['last_reading'] = data.get('value')
            device_status[data['sensor_type']]['status'] = 'online'
        
        return jsonify({'success': True, 'data': data}), 201

@app.route('/api/devices', methods=['GET'])
def get_devices():
    """Get all device information"""
    return jsonify({
        'devices': device_status,
        'total_devices': len(device_status),
        'online_devices': sum(1 for d in device_status.values() if d['status'] == 'online'),
        'timestamp': datetime.utcnow().isoformat()
    })

@app.route('/api/devices/<device_id>', methods=['GET', 'PUT'])
def device_endpoint(device_id):
    """Get or update specific device"""
    if device_id not in device_status:
        return jsonify({'error': 'Device not found'}), 404
    
    if request.method == 'GET':
        return jsonify({
            'device_id': device_id,
            'device': device_status[device_id],
            'timestamp': datetime.utcnow().isoformat()
        })
    
    elif request.method == 'PUT':
        _ok, _err = _require_write_auth()
        if not _ok:
            return _err
        data = request.get_json()
        if not data:
            return jsonify({'error': 'No data provided'}), 400
        
        # Update device status
        device_status[device_id].update(data)
        return jsonify({
            'success': True,
            'device_id': device_id,
            'device': device_status[device_id]
        })

@app.route('/api/system/info', methods=['GET'])
def system_info():
    """Get system information"""
    return jsonify({
        'system': {
            'service': SERVICE_NAME,
            'uptime': 'Running',
            'version': '1.0.0',
            'api_port': API_PORT
        },
        'statistics': {
            'total_sensor_readings': len(sensor_data),
            'total_devices': len(device_status),
            'online_devices': sum(1 for d in device_status.values() if d['status'] == 'online')
        },
        'timestamp': datetime.utcnow().isoformat()
    })

@app.route('/api/system/communicate', methods=['POST'])
def communicate_with_services():
    """Demonstrate inter-service communication"""
    _ok, _err = _require_write_auth()
    if not _ok:
        return _err
    try:
        # Example: Check if web service is healthy
        web_health = requests.get('http://web-backend:80/health', timeout=5)
        
        # Example: Get Portainer status (this would need Portainer API credentials in real use)
        portainer_status = "accessible"  # Simplified for demo
        
        return jsonify({
            'service_communication': {
                'web_backend': {
                    'status': 'healthy' if web_health.status_code == 200 else 'unhealthy',
                    'response_time': web_health.elapsed.total_seconds()
                },
                'portainer': {
                    'status': portainer_status
                }
            },
            'timestamp': datetime.utcnow().isoformat()
        })
    except Exception as e:
        app.logger.error("Exception in /api/system/communicate: %s\n%s", e, traceback.format_exc())
        return jsonify({
            'error': 'Communication failed',
            'details': 'Internal server error',
            'timestamp': datetime.utcnow().isoformat()
        }), 500

@app.route('/api/system/update', methods=['POST'])
def trigger_system_update():
    """
    Trigger system update by executing the update script.
    Note: This requires proper authentication and should only be accessible to administrators.
    In production, this should be properly secured with authentication middleware.
    """
    try:
        data = request.get_json() or {}
        app.logger.info("Update request received: %s", data)
        
        # Basic security check - require an admin token
        # In production, implement proper authentication (OAuth, JWT, etc.)
        auth_header = request.headers.get('Authorization', '')
        admin_token = os.getenv('ADMIN_TOKEN', '')
        
        # Use constant-time comparison to prevent timing attacks
        if not admin_token:
            app.logger.warning("ADMIN_TOKEN not configured")
            return jsonify({
                'error': 'Unauthorized',
                'message': 'System updates are not configured. Set ADMIN_TOKEN environment variable.',
                'timestamp': datetime.utcnow().isoformat()
            }), 401
        
        if not auth_header.startswith('Bearer '):
            app.logger.warning("Missing or invalid Authorization header from %s", request.remote_addr)
            return jsonify({
                'error': 'Unauthorized',
                'message': 'Valid authentication token required for system updates',
                'timestamp': datetime.utcnow().isoformat()
            }), 401
        
        provided_token = auth_header[7:]
        if not secrets.compare_digest(provided_token, admin_token):
            app.logger.warning("Invalid token attempt from %s", request.remote_addr)
            return jsonify({
                'error': 'Unauthorized',
                'message': 'Invalid authentication token',
                'timestamp': datetime.utcnow().isoformat()
            }), 401
        
        # In a real deployment, this would trigger the update script
        # For security, this should run with proper permissions via a privileged helper service
        
        # Since we're in a container, we'll return a response indicating
        # that the update should be triggered manually or via a proper
        # orchestration system
        
        return jsonify({
            'status': 'accepted',
            'message': 'Update request authenticated. Run the update script on the host system to complete the update.',
            'note': 'For security, automated updates must be run on the host with proper privileges.',
            'timestamp': datetime.utcnow().isoformat()
        }), 202
        
    except Exception as e:
        app.logger.error("Exception in /api/system/update: %s\n%s", e, traceback.format_exc())
        return jsonify({
            'error': 'Update request failed',
            'details': 'Internal server error',
            'timestamp': datetime.utcnow().isoformat()
        }), 500

@app.route('/api/services/status', methods=['GET'])
def get_services_status():
    """Check and return live health status of all Docker services"""
    services_to_check = [
        {'id': 'nginx',          'url': 'http://web-backend:80/health',           'timeout': 3},
        {'id': 'portainer',      'url': 'http://portainer:9000/api/system/status', 'timeout': 5},
        {'id': 'iot-api',        'url': f'http://127.0.0.1:{API_PORT}/health', 'timeout': 3},
        {'id': 'pihole',         'url': 'http://pihole:80/',                       'timeout': 3},
        {'id': 'n8n',            'url': 'http://n8n:5678/',                        'timeout': 5},
        {'id': 'wordpress',      'url': 'http://wordpress:80/',                    'timeout': 5},
        {'id': 'openwebui',      'url': 'http://openwebui:8080/',                  'timeout': 5},
        {'id': 'searxng',        'url': 'http://searxng:8080/',                    'timeout': 5},
    ]

    # trust_env=False: internal probes must never go through an http_proxy
    # set in the container environment.
    _status_session = requests.Session()
    _status_session.trust_env = False

    def check_service(service):
        try:
            resp = _status_session.get(
                service['url'],
                timeout=service['timeout'],
                # Do not follow redirects: this is a liveness probe, and
                # WordPress 301-redirects plain-HTTP probes to its HTTPS
                # site URL after install, which is unresolvable from
                # inside the Docker network and would read as 'down'.
                allow_redirects=False
            )
            status = 'running' if resp.status_code < 500 else 'degraded'  # any response means container is up
            return service['id'], {
                'status': status,
                'http_status': resp.status_code,
                'response_time_ms': int(resp.elapsed.total_seconds() * 1000)
            }
        except requests.exceptions.ConnectionError:
            return service['id'], {'status': 'down'}
        except requests.exceptions.Timeout:
            return service['id'], {'status': 'timeout'}
        except Exception as exc:
            app.logger.warning("Status check failed for %s: %s", service['id'], exc)
            return service['id'], {'status': 'unknown'}

    results = {}
    max_workers = min(len(services_to_check), 10)
    with concurrent.futures.ThreadPoolExecutor(max_workers=max_workers) as executor:
        futures = {executor.submit(check_service, svc): svc for svc in services_to_check}
        for future in concurrent.futures.as_completed(futures):
            service = futures[future]
            try:
                service_id, result = future.result()
                results[service_id] = result
            except Exception as exc:
                app.logger.warning(
                    "Unexpected status check failure for %s (%s): %s",
                    service['id'],
                    type(exc).__name__,
                    exc
                )
                results[service['id']] = {'status': 'unknown'}

    resp = jsonify({
        'services': results,
        'timestamp': datetime.utcnow().isoformat()
    })
    resp.headers['Cache-Control'] = 'no-store'
    return resp



@app.route('/api/system/metrics', methods=['GET'])
def system_metrics():
    """Host metrics collected by scripts/collect-metrics.py on the host. The iot-service has no Docker socket, so the collector writes JSON into the configs/iot bind mount (/app/config) and this endpoint serves it read-only. 503 until the first collection runs."""
    path = Path(os.environ.get('SERVICEPI_METRICS_FILE', '/app/config/system_metrics.json'))
    try:
        payload = json.loads(path.read_text(encoding='utf-8'))
    except FileNotFoundError:
        return jsonify({'error': 'Metrics not yet collected', 'hint': 'Install scripts/collect-metrics.py on the host (see docs/METRICS.md).'}), 503
    except (OSError, json.JSONDecodeError):
        return jsonify({'error': 'Metrics file is unreadable'}), 503
    if not isinstance(payload, dict):
        return jsonify({'error': 'Metrics file is unreadable'}), 503
    resp = jsonify(payload)
    resp.headers['Cache-Control'] = 'no-store'
    return resp


@app.route('/api/settings', methods=['GET'])
def get_settings():
    resp = jsonify(_settings_store.public_view())
    resp.headers['Cache-Control'] = 'no-store'
    return resp


@app.route('/api/settings', methods=['PUT'])
def put_settings():
    _ok, _err = _require_write_auth()
    if not _ok:
        return _err
    cleaned, errors = _settings_store.validate_patch(request.get_json(silent=True))
    if errors:
        return jsonify({'error': 'Invalid settings', 'errors': errors}), 400
    try:
        merged = _settings_store.load()
        merged.update(cleaned)
        _settings_store.save(None, merged)
    except OSError as exc:
        app.logger.error('Settings save failed: %s', exc)
        return jsonify({'error': 'Could not save settings'}), 500
    restart_keys = [k for k in cleaned if _settings_store.SCHEMA[k]['effect'] == 'restart']
    return jsonify({'saved': True, 'requires_restart': restart_keys, 'note': 'Restart settings are staged; run scripts/apply-settings.sh on the host to apply them to .env.', **_settings_store.public_view()}), 200


@app.route('/api/settings/export', methods=['GET'])
def export_settings():
    admin_token = os.getenv('ADMIN_TOKEN', '')
    if not admin_token:
        return jsonify({'error': 'Export is disabled until ADMIN_TOKEN is configured'}), 401
    auth_header = request.headers.get('Authorization', '')
    if not auth_header.startswith('Bearer ') or not secrets.compare_digest(auth_header[7:], admin_token):
        return jsonify({'error': 'Unauthorized'}), 401
    lines = _settings_store.pending_env()
    body = '# ServicePi .env update exported from Settings\n' + ''.join(f'{k}={v}\n' for k, v in sorted(lines.items()))
    resp = app.response_class(body, mimetype='text/plain')
    resp.headers['Content-Disposition'] = 'attachment; filename=servicepi.env.update'
    resp.headers['Cache-Control'] = 'no-store'
    return resp

if __name__ == '__main__':
    print(f"Starting {SERVICE_NAME} API on port {API_PORT}")
    app.run(host='0.0.0.0', port=API_PORT, debug=False)
