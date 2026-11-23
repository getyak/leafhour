#!/usr/bin/env python3
"""Prepare the pinned gateway on the Mac; no credentials are read or rendered.

The system Ruby/Psych parser reads the checked-in YAML. The output is JSON,
which Envoy accepts as YAML, and retains the original credential placeholders.
"""
import argparse
import copy
import json
import os
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
TEMPLATES = (
    'confirmation', 'recovery', 'magic-link', 'invite', 'email-change',
    'reauthentication', 'password-changed-notification',
    'email-changed-notification', 'phone-changed-notification',
    'identity-linked-notification', 'identity-unlinked-notification',
    'mfa-factor-enrolled-notification', 'mfa-factor-unenrolled-notification',
)
FILTER = 'type.googleapis.com/envoy.config.route.v3.FilterConfig'
HCM = 'type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager'


def unrestricted_response():
    return {
        'envoy.filters.http.basic_auth': {'@type': FILTER, 'disabled': True},
        'envoy.filters.http.rbac': {
            '@type': 'type.googleapis.com/envoy.extensions.filters.http.rbac.v3.RBACPerRoute',
            'rbac': {'rules': {'action': 'ALLOW', 'policies': {
                'response_only': {'permissions': [{'any': True}], 'principals': [{'any': True}]}
            }}},
        },
    }


def header(name, value):
    return {'header': {'key': name, 'value': value}, 'append_action': 'OVERWRITE_IF_EXISTS_OR_ADD'}


def prepare(config):
    manager = config['resources'][0]['filter_chains'][0]['filters'][0]['typed_config']
    hosts = manager['route_config']['virtual_hosts']
    if len(hosts) != 1 or hosts[0]['domains'] != ['*']:
        raise ValueError('Unexpected pinned gateway baseline')
    internal = hosts[0]
    routes = []
    for suffix, methods in [('authorize', ['GET']), ('callback', ['GET', 'POST']),
                            ('verify', ['GET', 'POST']), ('.well-known/jwks.json', ['GET'])]:
        source = next(r for r in internal['routes'] if r.get('match', {}).get('prefix') == '/auth/v1/' + suffix)
        route = copy.deepcopy(source)
        route['name'] = 'public-auth-' + suffix.replace('/', '-')
        route['match'] = {'path': '/auth/v1/' + suffix, 'headers': [{
            'name': ':method', 'string_match': {'safe_regex': {'regex': '(' + '|'.join(methods) + ')'}}
        }]}
        routes.append(route)
    protected_source = next(r for r in internal['routes'] if r.get('name') == 'auth-v1-protected')
    operations = [
        ('GET', 'health|settings|user|user/identities|user/identities/authorize'),
        ('POST', 'token|logout|otp|recover|resend|signup|reauthenticate'),
        ('PUT', 'user'),
        ('DELETE', 'user/identities/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'),
    ]
    for method, paths in operations:
        protected = copy.deepcopy(protected_source)
        protected['match'] = {'safe_regex': {'regex': '/auth/v1/(' + paths + ')'}, 'headers': [
            {'name': ':method', 'string_match': {'safe_regex': {'regex': '(' + method + '|OPTIONS)'}}}
        ]}
        del protected['route']['prefix_rewrite']
        protected['route']['regex_rewrite'] = {'pattern': {'regex': '^/auth/v1/'}, 'substitution': '/'}
        routes.append(protected)
    # Only redeem already-issued, object-bound Storage signatures. Signing,
    # bucket/list/S3 and ordinary object CRUD remain on the private listener.
    storage = next(r for r in internal['routes'] if r.get('match', {}).get('prefix') == '/storage/v1/')
    for operation, methods in [('sign', 'GET|HEAD|OPTIONS'), ('upload/sign', 'PUT|OPTIONS')]:
        for origin in [{'name': 'origin', 'present_match': False}, {
            'name': 'origin', 'string_match': {'safe_regex': {
                'regex': r'https://(acceptance\.|data\.)?leafhour\.com'
            }},
        }]:
            signed = copy.deepcopy(storage)
            signed['name'] = 'storage-signed-' + operation.replace('/', '-')
            signed['match'] = {
                'safe_regex': {'regex': '/storage/v1/object/' + operation + '/reader-originals/.+'},
                'headers': [{'name': ':method', 'string_match': {'safe_regex': {'regex': methods}}}, origin],
                'query_parameters': [{'name': 'token', 'string_match': {'safe_regex': {'regex': '[A-Za-z0-9_.-]+'}}}],
            }
            del signed['route']['prefix_rewrite']
            signed['route']['regex_rewrite'] = {'pattern': {'regex': '^/storage/v1/'}, 'substitution': '/'}
            routes.append(signed)
    routes.append({
        'name': 'auth-acceptance-callback', 'match': {'path': '/acceptance/callback', 'headers': [
            {'name': ':method', 'string_match': {'exact': 'GET'}}
        ]},
        'direct_response': {'status': 200, 'body': {'inline_string': 'Authentication callback received. Return to the verification client.'}},
        'response_headers_to_add': [header('Content-Type', 'text/plain; charset=utf-8'),
                                    header('Cache-Control', 'no-store'), header('Referrer-Policy', 'no-referrer'),
                                    header('Content-Security-Policy', "default-src 'none'")],
        'typed_per_filter_config': unrestricted_response(),
    })
    routes.append({'name': 'public-auth-deny', 'match': {'prefix': '/'},
                   'direct_response': {'status': 404}, 'typed_per_filter_config': unrestricted_response()})
    public = {
        'name': 'leafhour-public-auth', 'domains': ['data.leafhour.com', 'data.leafhour.com:443'],
        'request_headers_to_add': [header('X-Forwarded-Host', 'data.leafhour.com'),
                                   header('X-Forwarded-Proto', 'https'), header('X-Forwarded-Port', '443')],
        'response_headers_to_add': [header('Cache-Control', 'no-store'), header('Referrer-Policy', 'no-referrer'),
                                    header('X-Content-Type-Options', 'nosniff')],
        'cors': {'allow_origin_string_match': [{'exact': 'https://leafhour.com'},
                                               {'exact': 'https://acceptance.leafhour.com'},
                                               {'exact': 'https://data.leafhour.com'}],
                 'allow_methods': 'GET,HEAD,POST,PUT,DELETE,OPTIONS',
                 'allow_headers': 'authorization,apikey,content-type,x-client-info,range,cache-control,x-upsert',
                 'expose_headers': 'content-length,content-range,accept-ranges,etag',
                 'max_age': '600'},
        'routes': routes,
    }
    hosts.insert(0, public)
    template_routes = []
    for name in TEMPLATES:
        template_routes.append({
            'match': {'path': '/mail-templates/' + name + '.html', 'headers': [
                {'name': ':method', 'string_match': {'exact': 'GET'}}
            ]},
            'direct_response': {'status': 200, 'body': {'filename': '/etc/leafhour-mail-templates/' + name + '.html'}},
            'response_headers_to_add': [header('Content-Type', 'text/html; charset=utf-8'), header('Cache-Control', 'no-store')],
        })
    template_routes.append({'match': {'prefix': '/'}, 'direct_response': {'status': 404}})
    config['resources'].append({
        '@type': 'type.googleapis.com/envoy.config.listener.v3.Listener', 'name': 'leafhour-mail-templates',
        'per_connection_buffer_limit_bytes': 32768,
        'address': {'socket_address': {'address': '0.0.0.0', 'port_value': 8001}},
        'filter_chains': [{'filters': [{'name': 'envoy.filters.network.http_connection_manager', 'typed_config': {
            '@type': HCM, 'stat_prefix': 'private_mail_templates', 'normalize_path': True, 'merge_slashes': True,
            'path_with_escaped_slashes_action': 'REJECT_REQUEST',
            'route_config': {'name': 'private_mail_templates', 'max_direct_response_body_size_bytes': 65536,
                             'virtual_hosts': [{'name': 'private_mail_templates', 'domains': ['*'], 'routes': template_routes}]},
            'http_filters': [{'name': 'envoy.filters.http.router', 'typed_config': {
                '@type': 'type.googleapis.com/envoy.extensions.filters.http.router.v3.Router'
            }}],
        }}]}],
    })
    return config


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--templates-dir', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    for name in TEMPLATES:
        p = args.templates_dir / (name + '.html')
        if p.is_symlink() or not p.is_file() or not 0 < p.stat().st_size <= 65536:
            raise ValueError('Missing or invalid mail template: ' + name)
    baseline = subprocess.check_output([
        '/usr/bin/ruby', '-ryaml', '-rjson', '-e', 'puts JSON.generate(YAML.safe_load(File.read(ARGV[0])))',
        str(HERE / 'gateway/lds.template.yaml'),
    ], text=True)
    result = prepare(json.loads(baseline))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open('w') as f:
        os.chmod(args.output, 0o600)
        json.dump(result, f, ensure_ascii=False, indent=2)
        f.write('\n')
    print(json.dumps({'listeners': len(result['resources']), 'templates': len(TEMPLATES), 'credentialsRendered': False}))


if __name__ == '__main__':
    main()
