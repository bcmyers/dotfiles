# Input is the daemon's effective netmap. Match the reviewed personal-device
# model at enrollment, without persisting any addresses or editing the policy.
$status[0] as $s |
$s.Self.UserID as $owner |
[$s.Self.TailscaleIPs[],
 ($s.Peer[] | select(.UserID == $owner and ((.Tags // []) | length == 0)) | .TailscaleIPs[])] as $owned |
($owner != null and $owner != 0 and (($s.Self.Tags // []) | length == 0)) and
(.SSHPolicy.rules | length > 0 and
 all(.[];
   (.action.accept == true) and (.principals | length > 0) and
   all(.principals[]; .nodeIP as $ip |
     (keys == ["nodeIP"]) and ($ip != null) and ($owned | index($ip) != null))) and
 any(.[];
   ((.sshUsers.root // .sshUsers["*"]) | . == "root" or . == "=") and
   ((.sshUsers[$user] // .sshUsers["*"]) | . == $user or . == "=") and
   any(.principals[]; .nodeIP as $ip | ($s.Self.TailscaleIPs | index($ip)) == null)))
