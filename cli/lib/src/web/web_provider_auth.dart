/// Provider listing and interactive authentication (masked API key + OAuth
/// device-code flow) for the Glue Web UI.
library;

import 'dart:async';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// Handles `provider.*` JSON-RPC requests for the Web UI without writing to
/// stdout/stderr.
class WebProviderAuthController {
  WebProviderAuthController({
    required this.configGetter,
    required this.onAuthChanged,
    required this.notify,
  });

  final GlueConfig Function() configGetter;
  final String Function(String providerId) onAuthChanged;
  final void Function(String method, Map<String, Object?> params) notify;

  final Map<String, StreamSubscription<AuthFlowProgress>> _activeFlows = {};
  int _flowCounter = 0;

  /// Serializes all enabled catalog providers with live connection status.
  List<Map<String, Object?>> buildProviderList() {
    final config = configGetter();
    final providers = config.catalogData.providers.values
        .where((p) => p.enabled)
        .toList();
    return [
      for (final p in providers)
        {
          'id': p.id,
          'name': p.name,
          'authKind': _authKindWireName(p.auth.kind),
          'connected': _isConnected(config, p),
          'envVar': p.auth.envVar,
          'helpUrl': p.auth.helpUrl,
        },
    ];
  }

  /// Whether the active model's provider currently has valid credentials.
  bool isActiveProviderConnected() {
    final config = configGetter();
    return config.activeCredentialWarning() == null;
  }

  /// Handles `provider.list`.
  Map<String, Object?> list() => {'providers': buildProviderList()};

  /// Handles `provider.auth.start` for both API key and OAuth Device Code flows.
  Future<Map<String, Object?>> startAuth(Map<String, Object?> params) async {
    final providerId = (params['providerId'] as String? ?? '').trim();
    if (providerId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'providerId is required',
      );
    }
    final config = configGetter();
    final provider = config.catalogData.providers[providerId];
    if (provider == null) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Unknown provider "$providerId".',
      );
    }
    if (provider.auth.kind == AuthKind.none) {
      return {
        'kind': 'none',
        'providerId': provider.id,
        'providerName': provider.name,
        'message': '${provider.name} needs no credentials.',
      };
    }

    final adapter = config.adapters.lookup(provider.adapter);
    if (adapter == null) {
      throw WebRpcException(
        JsonRpcErrorCode.internalError,
        'No adapter registered for "${provider.adapter}".',
      );
    }

    final flow = await adapter.beginInteractiveAuth(
      provider: provider,
      store: config.credentials,
    );
    if (flow == null) {
      return {
        'kind': 'none',
        'providerId': provider.id,
        'providerName': provider.name,
        'message': '${provider.name} needs no interactive setup.',
      };
    }

    switch (flow) {
      case ApiKeyFlow():
        return {
          'kind': 'api_key',
          'providerId': flow.providerId,
          'providerName': flow.providerName,
          'envVar': flow.envVar,
          'envPresent': flow.envPresent != null && flow.envPresent!.isNotEmpty,
          'helpUrl': flow.helpUrl,
        };

      case DeviceCodeFlow():
        final flowId =
            'auth-${DateTime.now().millisecondsSinceEpoch}-${++_flowCounter}';
        _startDeviceCodePolling(flowId: flowId, provider: provider, flow: flow);
        return {
          'kind': 'device_code',
          'flowId': flowId,
          'providerId': flow.providerId,
          'providerName': flow.providerName,
          'verificationUri': flow.verificationUri,
          'userCode': flow.userCode,
          'pollIntervalSeconds': flow.pollInterval.inSeconds,
          'expiresAt': flow.expiresAt.toUtc().toIso8601String(),
        };

      case PkceFlow():
        return {
          'kind': 'unsupported',
          'providerId': flow.providerId,
          'providerName': flow.providerName,
          'message': 'PKCE OAuth is not implemented yet for ${provider.name}.',
        };
    }
  }

  void _startDeviceCodePolling({
    required String flowId,
    required ProviderDef provider,
    required DeviceCodeFlow flow,
  }) {
    // Stored in `_activeFlows` and cancelled on `cancelAuth` / `dispose`.
    // ignore: cancel_subscriptions
    final sub = flow.progress.listen(
      (event) {
        switch (event) {
          case AuthFlowPolling():
            notify(WebNotification.providerAuthProgress, {
              'flowId': flowId,
              'providerId': provider.id,
              'status': 'polling',
            });
          case AuthFlowSucceeded(:final fields):
            _activeFlows.remove(flowId);
            if (fields.isNotEmpty) {
              configGetter().credentials.setFields(provider.id, fields);
            }
            onAuthChanged(provider.id);
            notify(WebNotification.providerAuthProgress, {
              'flowId': flowId,
              'providerId': provider.id,
              'status': 'succeeded',
              'providers': buildProviderList(),
              'providerConnected': isActiveProviderConnected(),
            });
          case AuthFlowFailed(:final reason):
            _activeFlows.remove(flowId);
            notify(WebNotification.providerAuthProgress, {
              'flowId': flowId,
              'providerId': provider.id,
              'status': 'failed',
              'reason': reason,
            });
        }
      },
      onError: (Object error) {
        _activeFlows.remove(flowId);
        notify(WebNotification.providerAuthProgress, {
          'flowId': flowId,
          'providerId': provider.id,
          'status': 'failed',
          'reason': '$error',
        });
      },
      onDone: () {
        _activeFlows.remove(flowId);
      },
      cancelOnError: true,
    );
    _activeFlows[flowId] = sub;
  }

  /// Handles `provider.auth.submit` for masked API key entry.
  Map<String, Object?> submitApiKey(Map<String, Object?> params) {
    final providerId = (params['providerId'] as String? ?? '').trim();
    final apiKey = (params['apiKey'] as String? ?? '').trim();
    if (providerId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'providerId is required',
      );
    }

    final config = configGetter();
    final provider = config.catalogData.providers[providerId];
    if (provider == null) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Unknown provider "$providerId".',
      );
    }

    final envVar = provider.auth.envVar;
    final hasEnv = envVar != null && config.credentials.readEnv(envVar) != null;

    String message;
    if (apiKey.isEmpty) {
      if (!hasEnv) {
        throw const WebRpcException(
          JsonRpcErrorCode.invalidParams,
          'API key cannot be empty.',
        );
      }
      final refreshNote = onAuthChanged(provider.id);
      message =
          'Keeping env var \$$envVar. ${provider.name} connected.$refreshNote';
    } else {
      config.credentials.setFields(provider.id, {'api_key': apiKey});
      final refreshNote = onAuthChanged(provider.id);
      message = 'Connected to ${provider.name}.$refreshNote';
    }

    final connected = isActiveProviderConnected();
    final providers = buildProviderList();
    notify(WebNotification.sessionUpdated, {
      'providers': providers,
      'providerConnected': connected,
    });

    return {
      'ok': true,
      'message': message,
      'providers': providers,
      'providerConnected': connected,
    };
  }

  /// Handles `provider.auth.cancel` for an active OAuth device-code poll.
  Future<Map<String, Object?>> cancelAuth(Map<String, Object?> params) async {
    final flowId = (params['flowId'] as String? ?? '').trim();
    final sub = _activeFlows.remove(flowId);
    if (sub == null) return {'cancelled': false};
    await sub.cancel();
    return {'cancelled': true};
  }

  /// Handles `provider.remove` — deletes stored credentials from
  /// `~/.glue/credentials.json` and refreshes the active model if affected.
  Map<String, Object?> remove(Map<String, Object?> params) {
    final providerId = (params['providerId'] as String? ?? '').trim();
    if (providerId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'providerId is required',
      );
    }
    final config = configGetter();
    final provider = config.catalogData.providers[providerId];
    if (provider == null) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Unknown provider "$providerId".',
      );
    }

    config.credentials.remove(provider.id);
    final refreshNote = onAuthChanged(provider.id);
    final envVar = provider.auth.envVar;
    final envStillSet =
        envVar != null && config.credentials.readEnv(envVar) != null;
    final message = envStillSet
        ? 'Forgot stored credentials for ${provider.name}. '
              'Note: \$$envVar is still set and will keep being used.$refreshNote'
        : 'Forgot stored credentials for ${provider.name}.$refreshNote';

    final connected = isActiveProviderConnected();
    final providers = buildProviderList();
    notify(WebNotification.sessionUpdated, {
      'providers': providers,
      'providerConnected': connected,
    });

    return {
      'ok': true,
      'message': message,
      'providers': providers,
      'providerConnected': connected,
    };
  }

  /// Handles `provider.test` — validates credentials & adapter wiring.
  Map<String, Object?> testProvider(Map<String, Object?> params) {
    final providerId = (params['providerId'] as String? ?? '').trim();
    if (providerId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'providerId is required',
      );
    }
    final config = configGetter();
    final provider = config.catalogData.providers[providerId];
    if (provider == null) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Unknown provider "$providerId".',
      );
    }
    if (provider.auth.kind == AuthKind.none) {
      return {'ok': true, 'message': '${provider.name}: ok (no auth).'};
    }
    final adapter = config.adapters.lookup(provider.adapter);
    if (adapter == null) {
      return {
        'ok': false,
        'message': 'No adapter for wire protocol "${provider.adapter}".',
      };
    }
    final resolved = config.resolveProviderById(provider.id);
    switch (adapter.validate(resolved)) {
      case ProviderHealth.ok:
        return {'ok': true, 'message': '${provider.name}: ok.'};
      case ProviderHealth.missingCredential:
        return {
          'ok': false,
          'message':
              '${provider.name}: missing credential. Connect it via Providers.',
        };
      case ProviderHealth.unknownAdapter:
        return {
          'ok': false,
          'message':
              '${provider.name}: adapter "${provider.adapter}" failed validation.',
        };
    }
  }

  /// Cancels any active OAuth polling subscriptions.
  Future<void> dispose() async {
    final subs = _activeFlows.values.toList();
    _activeFlows.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
  }

  bool _isConnected(GlueConfig config, ProviderDef provider) {
    if (provider.auth.kind == AuthKind.none) return true;
    final adapter = config.adapters.lookup(provider.adapter);
    return adapter != null && adapter.isConnected(provider, config.credentials);
  }

  String _authKindWireName(AuthKind kind) => switch (kind) {
    AuthKind.none => 'none',
    AuthKind.apiKey => 'api_key',
    AuthKind.oauth => 'oauth',
  };
}
