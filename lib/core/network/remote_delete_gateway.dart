import '../errors/app_exceptions.dart';
import 'api_client.dart';
import 'connectivity_service.dart';

abstract class RemoteDeleteGateway {
  Future<void> deleteResource(String resourcePath, String id);
}

class ApiRemoteDeleteGateway implements RemoteDeleteGateway {
  final ApiClient apiClient;
  final ConnectivityService connectivityService;

  ApiRemoteDeleteGateway({
    required this.apiClient,
    required this.connectivityService,
  });

  @override
  Future<void> deleteResource(String resourcePath, String id) async {
    if (!await connectivityService.isOnline()) {
      throw NetworkRequiredException(
        'Deleting records requires an active internet connection.',
      );
    }
    final cleanPath =
        resourcePath.startsWith('/') ? resourcePath : '/$resourcePath';
    await apiClient.delete('$cleanPath/$id');
  }
}

class NoOpRemoteDeleteGateway implements RemoteDeleteGateway {
  const NoOpRemoteDeleteGateway();

  @override
  Future<void> deleteResource(String resourcePath, String id) async {}
}
