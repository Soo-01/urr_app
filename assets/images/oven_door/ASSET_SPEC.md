# 오븐 굽기 [E3] 에셋 규격

참고 이미지: `docs/오븐게임_컨셉_이미지_20261005.png` (따뜻한 빵집, 1인칭, 일러스트풍)

이 폴더에 아래 파일을 넣으면 게임이 자동으로 사용한다. **파일이 없으면 Canvas 도형으로 대신 그린다.**
화면 좌표는 1600×900 기준이다. 모두 PNG, 배경 투명(배경 이미지 제외).

| 파일 | 크기(px) | 그려지는 곳 | 주의 |
|---|---|---|---|
| `bg_bakery.png` | 1600×900 | 화면 전체 | 빵집 실내. 가운데는 오븐이 덮으므로 비워도 된다 |
| `oven_body.png` | 880×690 | 오븐 몸체 (화면 x 360~1240, y 150~840) | **오븐 속 자리(왼쪽 위 110,150 에서 660×470)는 투명**으로 비울 것. 오븐 속 불빛은 코드가 그린다 |
| `oven_door.png` | 660×470 | 닫힌 문 정면 | **위쪽이 경첩, 손잡이는 아래 가장자리 가로 막대**. 코드가 위로 들어 올리는 원근으로 변형한다. 유리창 포함 |
| `glove.png` | 512×512 | 문 손잡이를 잡은 손 | **오른손** 오븐 장갑, 정면, 손목 아래는 잘라 둘 것 (소매는 코드가 그린다). 왼팔이면 코드가 좌우를 뒤집는다 |
| `food_baguette.png` | 1024×256 | 오븐 아래쪽 가운데 → 화면 앞 가운데까지 정면으로 뻗은 바게트 | 가로로 누운 바게트. **왼쪽 끝 = 오븐 안쪽, 오른쪽 끝 = 플레이어 쪽**. 코드가 원근으로 늘려 그린다 |
| `icon_hand.png` | 128×128 | 왼쪽 HUD | 손바닥 아이콘 |
| `icon_timer.png` | 128×128 | 가운데 HUD | 스톱워치 아이콘 |
| `icon_bread.png` | 128×128 | 오른쪽 HUD | 바게트 아이콘 |

음식을 바꾸려면 `lib/games/games/oven_door_logic.dart`의 `OvenFoods`에 항목을 추가하고, 그 `id`로 `food_<id>.png`를 넣는다.

## AI 생성 프롬프트

공통 스타일:
`warm cozy bakery game asset, painterly illustration, soft golden lighting, rich textures, consistent with a first-person cooking game`

- **bg_bakery**: `interior of a cozy rustic bakery at evening, wooden ceiling beams, hanging warm pendant lamps, arched windows on both sides, shelves with jars and plants, center area left empty for a large oven, 16:9, no people`
- **oven_body**: `front view of a large heavy steel bakery oven, weathered metal, top handle bar, small orange indicator light and dial on the lower right, the oven opening is an empty transparent rectangle, isolated, transparent background`
- **oven_door**: `front view of a closed top-hinged steel oven door with a glass window, horizontal metal handle bar along the bottom edge, weathered texture, isolated, transparent background`
- **glove**: `right hand wearing a dark grey quilted oven mitt with a brown leather cuff, front view, gripping pose, cut at the wrist, isolated, transparent background`
- **food_baguette**: `a long golden crusty baguette with cheese and herbs on top, side view lying horizontally, isolated, transparent background`
- **icon_hand / icon_timer / icon_bread**: `simple flat white game HUD icon of an open palm / a stopwatch / a baguette, thick outline, transparent background`

녹색 배경으로 생성해 배경을 지우는 방법은 `docs/sprite_creation_guide.md`를 따른다.
