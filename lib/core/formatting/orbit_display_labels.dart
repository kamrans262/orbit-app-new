/// Presentation-only labels. Do not use these strings in API payloads.
abstract final class OrbitDisplayLabels {
  static String duration(String value)=>switch(value){
    'one_hour'=>'One Hour',
    'until_tonight'=>'Until Tonight',
    'manual'=>'Until I Stop',
    'always'=>'Always',
    'until_leaving'=>'Until I Leave',
    _=>'Not Set',
  };
  static String audience(String value)=>switch(value){
    'person'=>'Friend',
    'circle'=>'Circle',
    'everyone'=>'Everyone',
    'only_me'=>'Only Me',
    'accepted_friends'=>'All Friends',
    'selected_friends'=>'Selected Friends',
    'selected_circles'=>'Selected Circles',
    _=>'Sharing',
  };
  static String status(String value)=>switch(value){
    'active'=>'Active',
    'paused'=>'Paused',
    'updated'=>'Updated',
    'precise'=>'Precise',
    'approximate'=>'Approximate',
    'invited'=>'Invited',
    'joined'=>'Joined',
    'declined'=>'Declined',
    'left'=>'Left',
    'scheduled'=>'Scheduled',
    'cancelled'=>'Cancelled',
    'resolved'=>'Resolved',
    'pending'=>'Pending',
    'requested'=>'Requested',
    'accepted'=>'Accepted',
    'revoked'=>'Revoked',
    'expired'=>'Expired',
    'acknowledged'=>'Responded',
    'owner'=>'Owner',
    'admin'=>'Admin',
    'member'=>'Member',
    'restricted'=>'Restricted',
    'moderator'=>'Moderator',
    _=>'Unavailable',
  };
}
