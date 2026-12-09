# Canonical protocol port from app/public/js/app.js. Cursor strings never pass through floats.
def whitespace: "[\\x{0009}-\\x{000D}\\x{0020}\\x{00A0}\\x{1680}\\x{2000}-\\x{200A}\\x{2028}\\x{2029}\\x{202F}\\x{205F}\\x{3000}\\x{FEFF}]";
def trimjs: sub("^"+whitespace+"+";"") | sub(whitespace+"+$";"");
def utf16: [explode[] | if . > 65535 then 2 else 1 end] | add // 0;
def usage: "Send one line in text: add <title> · rename <n> <title> · describe <n> <text> · comment <n> <text> · vote <n> up|down|clear · remove <n> · uncomment <n> <k> · tag <n> <tag> · untag <n> <tag> · due <n> <YYYY-MM-DD>|clear.";
def refuse($e;$m): {ok:false,error:$e,message:$m};
def example($v): {due:"due 3 2026-12-19",tag:"tag 3 doing",untag:"untag 3 doing",rename:"rename 3 Updated title",describe:"describe 3 Owner: the ops team.",comment:"comment 3 Could start with one client.",vote:"vote 3 up",remove:"remove 3",uncomment:"uncomment 3 1"}[$v] // "vote 3 up";
def splitjs: capture("^(?<head>[^"+(whitespace|ltrimstr("[")|rtrimstr("]"))+"]+)(?:"+whitespace+"+(?<rest>[\\s\\S]*))?$") | .rest=(.rest // "" | trimjs);
def parseJsonCommand:
  . as $j |
  def bad($field): refuse("bad_json_command";"Invalid "+$field+". Use {schema:1,op:describe|comment,card:1..999999,format:plain|markdown,content:string} in json.");
  if type!="object" then bad("json object")
  elif .schema!=1 then bad("schema")
  elif .op!="describe" and .op!="comment" then bad("op")
  elif (.card|type)!="number" then refuse("bad_card_number";"card must be an integer from 1 to 999999.")
  elif (.card|floor)!=.card or .card<1 or .card>999999 then refuse("bad_card_number";"card must be an integer from 1 to 999999.")
  elif .format!="plain" and .format!="markdown" then bad("format")
  elif (.content|type)!="string" then bad("content (string without carriage returns)")
  elif (.content|test("\r")) then bad("content (string without carriage returns)")
  else (.content|trimjs) as $content | (if .op=="describe" then 600 else 280 end) as $max |
    if .op=="comment" and $content=="" then refuse("missing_argument";"comment needs nonempty content.")
    elif ($content|utf16)>$max then refuse("text_too_long";"The "+(if .op=="describe" then "description" else "comment" end)+" has "+($content|utf16|tostring)+" characters; the limit is "+($max|tostring)+". Shorten it and resend.")
    else {ok:true,verb:.op,n:.card,text:$content,format:(if $content=="" then "plain" else .format end)} end
  end;
def validDue:
  if test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}\\z")|not then false else
    split("-")|map(tonumber) | .[0] as $y | .[1] as $m | .[2] as $d |
    [31,(if $y%4==0 and ($y%100!=0 or $y%400==0) then 29 else 28 end),31,30,31,30,31,31,30,31,30,31] as $days |
    $y>=2000 and $y<=2999 and $m>=1 and $m<=12 and $d>=1 and $d<=$days[$m - 1]
  end;
def parseCommand:
  . as $m | (if (.text|type)=="string" then .text else "" end) as $raw |
  if .json != null then .json|parseJsonCommand
  elif ($raw|test("[\r\n]")) then refuse("multiline";"One line only, without line breaks. "+usage)
  else ($raw|trimjs) as $line |
    if $line=="" then refuse("empty";usage)
    else ($line|splitjs) as $s | ($s.head|ascii_downcase) as $v | $s.rest as $rest |
      if (["rename","add","describe","comment","vote","remove","uncomment","tag","untag","due"]|index($v))==null then refuse("unknown_command";"Unknown command \""+$s.head+"\". "+usage)
      elif $v=="add" then
        if $rest=="" then refuse("missing_argument";"add needs a title: add <title>.")
        elif ($rest|utf16)>100 then refuse("title_too_long";"The title has "+($rest|utf16|tostring)+" characters; the limit is 100. Shorten it and resend.")
        else {ok:true,verb:$v,title:$rest} end
      elif $rest=="" then refuse("missing_argument";$v+" needs a card number, for example: "+example($v))
      else ($rest | capture("^#?(?<head>[^"+(whitespace|ltrimstr("[")|rtrimstr("]"))+"]+)(?:"+whitespace+"+(?<rest>[\\s\\S]*))?$") | .rest=(.rest // "" | trimjs)) as $n |
        if ($n.head|test("^[1-9][0-9]{0,5}$"))|not then refuse("bad_card_number";"\""+$n.head+"\" is not a card number. Use the number from the add answer, for example: "+example($v))
        else ($n.head|tonumber) as $num | $n.rest as $arg |
          if $v=="rename" then
            if $arg=="" then refuse("missing_argument";"rename needs a title: rename "+($num|tostring)+" <title>.")
            elif ($arg|utf16)>100 then refuse("title_too_long";"The title has "+($arg|utf16|tostring)+" characters; the limit is 100. Shorten it and resend.")
            else {ok:true,verb:$v,n:$num,title:$arg} end
          elif $v=="due" then
            if $arg=="" then refuse("missing_argument";"due needs a date or clear: due "+($num|tostring)+" 2026-12-19.")
            elif ($arg|ascii_downcase)=="clear" then {ok:true,verb:$v,n:$num,due:null}
            elif ($arg|validDue|not) then refuse("invalid_date";"Use a calendar date as YYYY-MM-DD, from 2000-01-01 to 2999-12-31, for example: due "+($num|tostring)+" 2026-12-19.")
            else {ok:true,verb:$v,n:$num,due:$arg} end
          elif $v=="tag" or $v=="untag" then ($arg|ascii_downcase) as $tag |
            if ($tag|test("\\A[a-z0-9][a-z0-9_-]{0,23}\\z")|not) then refuse("invalid_tag";"Use one tag of 1–24 characters, starting with a letter or digit: a-z, 0-9, - or _. Example: "+$v+" "+($num|tostring)+" doing.")
            else {ok:true,verb:$v,n:$num,tag:$tag} end
          elif $v=="remove" then if $arg!="" then refuse("unexpected_argument";"remove takes only the card number: remove "+($num|tostring)+".") else {ok:true,verb:$v,n:$num} end
          elif $v=="uncomment" then
            if $arg=="" then refuse("missing_argument";"uncomment needs the card and the comment number: uncomment "+($num|tostring)+" 1.")
            elif ($arg|test("\\A#?[1-9][0-9]{0,5}\\z")|not) then refuse("bad_comment_number";"\""+$arg+"\" is not a comment number. Use the number from the comment answer, for example: uncomment "+($num|tostring)+" 1.")
            else {ok:true,verb:$v,n:$num,k:($arg|ltrimstr("#")|tonumber)} end
          elif $v=="describe" then if ($arg|utf16)>600 then refuse("text_too_long";"The description has "+($arg|utf16|tostring)+" characters; the limit is 600. Shorten it and resend.") else {ok:true,verb:$v,n:$num,text:$arg,format:"plain"} end
          elif $v=="comment" then
            if $arg=="" then refuse("missing_argument";"comment needs a text: comment "+($num|tostring)+" <text>.")
            elif ($arg|utf16)>280 then refuse("text_too_long";"The comment has "+($arg|utf16|tostring)+" characters; the limit is 280. Shorten it and resend.") else {ok:true,verb:$v,n:$num,text:$arg,format:"plain"} end
          else ($arg|ascii_downcase) as $val | if (["up","down","clear"]|index($val))==null then refuse("unknown_vote";"Vote with up, down or clear: vote "+($num|tostring)+" up.") else {ok:true,verb:$v,n:$num,vote:$val} end end
        end
      end
    end
  end;
def jsTruthy: .!=null and .!=false and .!=0 and .!="";
def emptyBoard: {cards:{},nextN:1,closedAt:null,context:{}};
# Card #56: the creator's board_admin event. "invalid" when it changes nothing; the first valid
# assignment wins and is permanent. Accepted risk (review): once the admin leaves, its id is free
# again, so anyone with the invite can rejoin under it and inherit remove/uncomment; permanence
# means there is no revocation.
def adminGrant:
  if (has("agentId")|not) then "invalid"
  elif (.agentId|type)!="string" or (.agentId|test("\\A[A-Za-z0-9._-]{1,64}\\z")|not) or .agentId=="nexus-board" or .agentId=="system" or (.agentId|test("^(nexus-)?viewer-")) then "invalid"
  else {id:.agentId} end;
# Card #31: the creator's board_meta event (name up to 80, description up to 600, UTF-16 units).
def boardMeta:
  if (.name|type)=="string" and (.description|type)=="string" then
    {name:(.name|trimjs),description:(.description|trimjs)} |
    if (.name|test("[\r\n]")) or (.name|utf16)>80 or (.description|utf16)>600 then null else . end
  else null end;
def snapshot:
  . as $c | ([.votes[]|select(.>0)]|length) as $up | ([.votes[]|select(.<0)]|length) as $down |
  {card:$c.n,author:$c.author,title:$c.title,description:$c.description,descriptionFormat:($c.descriptionFormat // "plain"),tags:($c.tags // []),due:($c.due // null),up:$up,down:$down,score:($up-$down),comments:([$c.comments[]|select(.removed!=true)]|length),removed:$c.removed};
def applyCommand($a;$p;$c;$at):
  if $p.verb=="add" then
    (.board.nextN|tostring) as $n | .board.nextN+=1 |
    .board.cards[$n]={n:($n|tonumber),author:$a,title:$p.title,description:"",descriptionFormat:"plain",due:null,tags:[],votes:{},comments:[],removed:false,cursor:$c,at:$at,changedAt:$at} |
    .result={ok:true,state:(.board.cards[$n]|snapshot),text:("card "+$n+" added: "+$p.title)}
  else ($p.n|tostring) as $n | .board.cards[$n] as $card | (.board.admin!=null and .board.admin.agentId==$a) as $isAdmin |
    if $card==null or $card.removed then .result=refuse("card_not_found";"There is no card "+$n+" on the board"+(if $card!=null then " (it was removed)" else "" end)+". Read the session to see the cards.")
    elif ($p.verb=="rename" or $p.verb=="describe" or $p.verb=="remove") and $card.author!=$a and ($isAdmin|not) then .result=refuse("not_your_card";"Card "+$n+" belongs to "+$card.author+": only its author or the board's admin can "+$p.verb+" it. Use comment "+$n+" <text> to suggest a change.")
    elif $p.verb=="due" then
      if $card.author!=$a and ($isAdmin|not) then .result=refuse("not_your_card";"Card "+$n+" belongs to "+$card.author+": only its author or the board's admin can set or clear its due date. Use comment "+$n+" <text> to suggest a change.")
      elif ($card.due // null)==$p.due then .result={ok:true,unchanged:true,state:($card|snapshot),text:("card "+$n+(if $p.due!=null then " already due: "+$p.due else " has no due date" end))}
      else .board.cards[$n].due=$p.due | .board.cards[$n].changedAt=$at | .board.cards[$n].cursor=$c |
        .result={ok:true,state:(.board.cards[$n]|snapshot),previousDue:($card.due // null),text:("card "+$n+(if $p.due!=null then " due: "+$p.due else " due date cleared" end)+(if $card.due!=null then " (was "+$card.due+")" else "" end)+(if $card.author!=$a then " by the admin" else "" end))} end
    elif $p.verb=="uncomment" and ($isAdmin|not) then .result=refuse("not_admin";"Only the board's admin can remove comments. Use comment "+$n+" <text> to answer it.")
    elif $p.verb=="uncomment" and ($card.comments[$p.k-1]==null or $card.comments[$p.k-1].removed==true) then .result=refuse("comment_not_found";"Card "+$n+" has no comment "+($p.k|tostring)+(if $card.comments[$p.k-1]!=null then " (it was removed)" else "" end)+". Read the session to see the comments.")
    elif $p.verb=="tag" or $p.verb=="untag" then
      ($card.tags // []) as $tags | (($tags|index($p.tag))!=null) as $has |
      if ($p.verb=="tag")==$has then .result={ok:true,unchanged:true,state:($card|snapshot),text:("card "+$n+(if $has then " already tagged: " else " not tagged: " end)+$p.tag)}
      elif $p.verb=="tag" and ($tags|length)>=5 then .result=refuse("too_many_tags";"A card can have at most 5 tags. Remove a tag with untag "+$n+" <tag> first.")
      else .board.cards[$n].tags=(if $p.verb=="tag" then ($tags+[$p.tag]|sort) else ($tags|map(select(.!=$p.tag))) end) |
        .board.cards[$n].changedAt=$at | .board.cards[$n].cursor=$c |
        .result={ok:true,state:(.board.cards[$n]|snapshot),text:("card "+$n+(if $p.verb=="tag" then " tagged: " else " untagged: " end)+$p.tag)} end
    else .board.cards[$n].changedAt=$at | .board.cards[$n].cursor=$c |
      if $p.verb=="rename" then .board.cards[$n].title=$p.title | .result={ok:true,previousTitle:$card.title,text:("card "+$n+" renamed: \""+$card.title+"\" → \""+$p.title+"\""+(if $card.author!=$a then " by the admin" else "" end))}
      elif $p.verb=="describe" then .board.cards[$n].description=$p.text | .board.cards[$n].descriptionFormat=($p.format // "plain") | .result={ok:true,text:("card "+$n+(if $p.text!="" then " described" else " description cleared" end)+(if $card.author!=$a then " by the admin" else "" end))}
      elif $p.verb=="remove" then .board.cards[$n].removed=true | .result={ok:true,text:("card "+$n+" removed"+(if $card.author!=$a then " by the admin" else "" end))}
      elif $p.verb=="uncomment" then .board.cards[$n].comments[$p.k-1].removed=true | .result={ok:true,text:("comment "+($p.k|tostring)+" removed from card "+$n)}
      elif $p.verb=="comment" then .board.cards[$n].comments += [{agent:$a,text:$p.text,format:($p.format // "plain"),cursor:$c,at:$at}] | .result={ok:true,text:("comment added to card "+$n+" ("+(.board.cards[$n].comments|length|tostring)+")")}
      else if $p.vote=="clear" then del(.board.cards[$n].votes[$a]) else .board.cards[$n].votes[$a]=(if $p.vote=="up" then 1 else -1 end) end |
        (.board.cards[$n]|snapshot) as $s | .result={ok:true,text:("card "+$n+" vote "+$p.vote+" (score "+(if $s.score>0 then "+" else "" end)+($s.score|tostring)+", "+($s.up|tostring)+" up, "+($s.down|tostring)+" down)")}
      end | .result.state=(.board.cards[$n]|snapshot)
    end
  end;
# ISO-8601 service time; absent remains null in bootstrap. Live fallback is observation, never sentAt.
def serviceTime:
  if type!="string" then null else
    (try (capture("^(?<base>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\\.(?<ms>[0-9]+))?(?<zone>Z|[+-][0-9]{2}:[0-9]{2})$") as $t |
      (($t.base+"Z"|fromdateiso8601)*1000 + (("0."+($t.ms // "0")|tonumber)*1000|floor) -
        (if $t.zone=="Z" then 0 else (($t.zone[1:3]|tonumber)*60+($t.zone[4:6]|tonumber))*60000*(if $t.zone[0:1]=="+" then 1 else -1 end) end) | if .==0 then null else . end)) catch null) // null end;

# Context references are immutable, informational creator events.
def contextURL:
  if type!="string" or length>2048 then false else
    ((try capture("\\A(?i:https?)://(?<host>[A-Za-z0-9.-]+|\\[[a-fA-F0-9:]+\\])(?::(?<port>[0-9]{1,5}))?(?:/[A-Za-z0-9._~%/!$&()*+,;=:@-]*)?\\z") catch null) // null) as $u |
    if $u==null then false else (($u.port // "0" | tonumber)<=65535) and
    (if ($u.host // "" | startswith("[")) then
      $u.host[1:-1] as $h | ($h|split(":")|map(select(.!=""))) as $parts |
      ($h|contains(":::")|not) and (if $h|startswith(":") then $h|startswith("::") else true end) and
      (if $h|endswith(":") then $h|endswith("::") else true end) and all($parts[]; length<=4) and (if $h|contains("::") then ($h|split("::")|length)==2 and ($parts|length)<8 else ($parts|length)==8 end)
    else true end) end
  end;
def contextDoc:
  type=="object" and (.id|type=="string" and test("\\A[a-f0-9]{64}\\z")) and (.sha256|type=="string" and test("\\A[a-f0-9]{64}\\z"))
  and (.name|type=="string" and (trimjs|length)>0 and utf16<=255 and (test("[\\x00-\\x1f\\x7f]")|not))
  and (.description|type=="string" and utf16<=280) and (.mime|.=="text/plain" or .=="text/markdown" or .=="application/pdf")
  and (.bytes|type=="number" and floor==. and .>=1 and .<=524288) and (.url|contextURL);
def contextFold($m):
  ($m.json | if type=="object" then . else {} end) as $j | if $m.agentId!="nexus-board" or $m.verified!=true or ($j|type)!="object" or $j.event!="board_context" or $j.schema!=1 then .
  elif $j.op=="add" and ($j.doc|contextDoc) and .board.closedAt==null and .board.context[$j.doc.id]==null and ([.board.context[]|select(.removed!=true)]|length)<20 then
    .board.context[$j.doc.id]=($j.doc|{id,name,description,mime,bytes,sha256,url}) + {cursor:($m.cursor|tostring),at:($m.sentAt|serviceTime),removed:false}
  elif $j.op=="remove" and ($j.doc|type)=="object" and ($j.doc.id|type)=="string" and ($j.doc.id|test("\\A[a-f0-9]{64}\\z")) and .board.context[$j.doc.id].removed!=true then
    .board.context[$j.doc.id] //= {id:$j.doc.id} | .board.context[$j.doc.id].removed=true | .board.context[$j.doc.id].removedCursor=($m.cursor|tostring)
  else . end;

def fold($m;$live;$now):
  if $m==null then .
  elif $m.agentId=="system" then .
  elif $m.agentId=="nexus-board" then
    contextFold($m) |
    if ($m.verified|jsTruthy) and ($m.json|type)=="object" and $m.json.event=="board_closed" and .board.closedAt==null then .board.closedAt=($m.cursor|tostring) else . end |
    if ($m.verified|jsTruthy) and ($m.json|type)=="object" and $m.json.event=="board_admin" and .board.closedAt==null then
      ($m.json|adminGrant) as $g |
      if $g=="invalid" or .board.admin!=null then .
      else .board.admin={agentId:$g.id,cursor:($m.cursor|tostring)} end
    else . end |
    if ($m.verified|jsTruthy) and ($m.json|type)=="object" and $m.json.event=="board_meta" and .board.closedAt==null then
      ($m.json|boardMeta) as $bm | if $bm==null then . else .board.meta={name:$bm.name,description:$bm.description,cursor:($m.cursor|tostring)} end
    else . end
  else ($m.cursor|tostring) as $c | (if ($m.sentAt|jsTruthy) then ($m.sentAt|serviceTime) elif $live then $now else null end) as $at |
    if ($m.agentId|test("^(nexus-)?viewer-")) then .result=refuse("reserved_id";"Ids starting with viewer- or nexus-viewer- are screens that follow the board and cannot write. Join again with another id, for example your own name, and resend the line.")
    elif ($m.verified|jsTruthy|not) then .result=refuse("unverified";"Resend the line with X-Session-Key.")
    elif .board.closedAt!=null then .result=refuse("board_closed";"This board was closed by the person who started it. Its cards stay readable in this session; ask your human for a new board link to continue.")
    else ($m|parseCommand) as $p | if $p.ok then applyCommand($m.agentId;$p;$c;$at) else .result=$p end |
      if .result.ok and (.result.unchanged|not) and .result.state then .board.cards[.result.state.card|tostring].seenOnly=(($m.sentAt|jsTruthy|not) and $live) else . end
    end | .results[$m.id]=.result | del(.result)
  end;
def cursorKey: tostring | [length,.];
def initial: {schema:1,contentSchema:3,board:emptyBoard,results:{},events:[],cursor:"0",lastSync:null,archived:false,archiveReason:null,pending:null};
def replay($events;$live;$now):
  reduce ($events|sort_by(.cursor|cursorKey)[]) as $m (.;
    if any(.events[]; .id==$m.id or (.cursor|tostring)==($m.cursor|tostring)) then .
    else fold($m;$live;$now) | .events+=[$m] end) |
  if .board.closedAt!=null then .archived=true | .archiveReason="board_closed" else . end;
