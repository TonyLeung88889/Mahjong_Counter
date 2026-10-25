/// Google／Apple 登入攞到嘅憑證（交俾伺服器驗證）。
class SocialCredential {
  const SocialCredential.google(this.token)
      : provider = 'google',
        rawNonce = null,
        displayName = null;

  const SocialCredential.apple(
    this.token, {
    required String this.rawNonce,
    this.displayName,
  }) : provider = 'apple';

  final String provider;
  final String token;
  final String? rawNonce;
  final String? displayName;

  Map<String, dynamic> toJson() => provider == 'google'
      ? {'idToken': token}
      : {
          'identityToken': token,
          'rawNonce': rawNonce,
          if (displayName != null) 'displayName': displayName,
        };
}

class LinkedIdentity {
  const LinkedIdentity({required this.provider, this.email, this.linkedAt});
  final String provider;
  final String? email;
  final DateTime? linkedAt;
}

class LinkedIdentities {
  const LinkedIdentities({required this.hasPassword, required this.items});

  factory LinkedIdentities.fromJson(Map<String, dynamic> j) => LinkedIdentities(
        hasPassword: j['hasPassword'] == true,
        items: [
          for (final i in (j['identities'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
            LinkedIdentity(
              provider: i['provider'] as String,
              email: i['email'] as String?,
              linkedAt: i['linkedAt'] is num
                  ? DateTime.fromMillisecondsSinceEpoch(
                      (i['linkedAt'] as num).toInt(),
                    )
                  : null,
            ),
        ],
      );

  final bool hasPassword;
  final List<LinkedIdentity> items;

  LinkedIdentity? of(String provider) {
    for (final i in items) {
      if (i.provider == provider) return i;
    }
    return null;
  }

  /// 解除呢個之後仲有冇登入方法。
  bool canUnlink(String provider) =>
      of(provider) != null && (items.length + (hasPassword ? 1 : 0)) > 1;
}
