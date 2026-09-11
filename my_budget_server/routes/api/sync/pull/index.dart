import 'dart:async';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:my_budget_server/data/sync_repository.dart';
import 'package:my_budget_server/http/api_responses.dart';

Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  final params = context.request.uri.queryParameters;
  final lastSync = parseLastSync(params['last_sync']);

  final repo = context.read<SyncRepository>();

  try {
    final limit = parsePullLimit(params['limit']);

    final result = await repo.getChanges(lastSync, limit: limit);

    return Response.json(body: {
      'changes': result.changes,
      'server_timestamp': result.lastTimestamp,
      'has_more': result.hasMore,
      // Which body of data the cursor above counts. A client that finds this
      // changed knows its cursor points into data that is gone and re-uploads
      // instead of reporting that there is nothing new.
      'dataset_id': await repo.datasetId(),
    });
  } catch (e, stackTrace) {
    return internalError('GET /api/sync/pull', e, stackTrace);
  }
}
