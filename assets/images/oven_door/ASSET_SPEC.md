# 오븐 굽기 [E3] 스프라이트 규격

참고 이미지: `docs/오븐게임_컨셉_이미지_20261005.png`

이 폴더에 아래 파일을 넣으면 게임이 자동으로 사용한다. **파일이 없으면 Canvas 도형으로 대신 그린다.**
화면 좌표는 1600×900 기준. 모두 PNG, 배경 투명(배경·오븐 속 이미지 제외).

## 1. 분위기

- **장소**: 해 질 녘의 아늑한 시골 빵집. 나무 들보, 벽돌 벽, 매달린 전등.
- **빛**: 주황·황금 조명. **가장 밝은 곳은 오븐 속 깊은 곳**이고, 배경은 한 단계 어둡게 둬서 시선이 가운데로 모이게 한다.
- **오븐 속**: **아주 깊은 터널**. 양쪽 선반 레일과 천장 조명이 뒤쪽 벽의 한 점으로 모인다(컨셉 이미지와 같음).
- **그림체**: 컨셉 이미지의 손으로 칠한 일러스트 톤 + **또렷한 윤곽**. 고령 환자가 보므로 문·손잡이·장갑·바게트는 형태가 분명해야 하고, 배경 가운데는 단순하게.
- **색 역할**: 무쇠 오븐은 어두운 회갈색, 장갑은 짙은 회색 + 갈색 가죽 손목, 바게트는 반죽(연한 크림) → 빵(황금 갈색). **붉은색은 쓰지 않는다**(게임의 경고색).

## 2. 파일 목록

### 필수 (코드에 자리가 있음)

| 파일 | 크기(px) | 그려지는 곳 | 조건 |
|---|---|---|---|
| `bg_bakery.png` | 1600×900 | 화면 전체 | 가운데(오븐 자리)는 단순하게. 사람·글자 없음 |
| `oven_body.png` | 880×690 | 오븐 몸체 (화면 x 360~1240, y 150~840) | **오븐 입구 자리(왼쪽 위 110,150 에서 660×470)는 투명**. 정면 |
| `oven_inside.png` | 660×470 | 오븐 입구 안쪽 전체 | **깊은 터널 원근**: 소실점이 가운데 약간 아래(입구 기준 330,240). 문이 닫혀 있으면 코드가 어둡게 덮는다 |
| `oven_door.png` | 684×494 | 문 판 정면 (레일을 따라 위로 미끄러짐) | **경첩 없는 평평한 판**, 가운데 유리창은 **완전히 투명하게 비울 것**(유리 너머로 빵이 익어 가는 모습이 보여야 함 — 옅은 색과 반사광은 코드가 얹음), **손잡이는 오른쪽 가장자리 아래쪽에 세로로**(왼팔이면 코드가 좌우 반전). 아래 가운데는 비워 둘 것(빵이 드나드는 길). 변형 없이 그대로 위로 옮겨 그린다. 레일과 바퀴는 코드가 그림 |
| `glove.png` | 512×512 | 문 아래 손잡이를 잡은 손 | **오른손** 오븐 장갑이 **세로 막대 손잡이를 옆에서 감아쥔** 모습(손등이 보이게), 막대는 그리지 않음. 손목에서 자름(소매는 코드가 그림). 왼팔이면 코드가 좌우 반전 |
| `food_baguette.png` | 1024×256 | 오븐 뒤쪽 벽 → 화면 앞 가운데까지 정면으로 뻗은 빵 | **다 구운** 바게트, 옆모습, 가로로 꽉 차게. **왼쪽 끝 = 오븐 안쪽, 오른쪽 끝 = 플레이어 쪽** |
| `tray.png` | 1024×384 | 바게트 아래 철판 (오븐 안쪽 → 화면 앞) | **위에서 내려다본** 직사각형 오븐 트레이, 가로로 꽉 차게. **왼쪽 끝 = 오븐 안쪽, 오른쪽 끝 = 플레이어 쪽**. 앞쪽 턱은 코드가 그린다 |
| `icon_hand.png` | 128×128 | 왼쪽 HUD | 손바닥 |
| `icon_timer.png` | 128×128 | 가운데 HUD | 스톱워치 |
| `icon_bread.png` | 128×128 | 오른쪽 HUD | 바게트 |

### 상태 그림 (있으면 사용)

| 파일 | 쓰이는 때 | 조건 |
|---|---|---|
| `food_baguette_raw.png` | 넣을 때(반죽). 굽는 동안 빵 그림으로 서서히 바뀐다 | `food_baguette`와 **같은 길이·굵기·위치** |
| `food_baguette_burnt.png` | 늦게 꺼내 탔을 때 | 같은 길이·굵기·위치 |

### 나중에 (코드 수정 필요)

| 파일 | 효과 |
|---|---|
| `hud_panel.png` | 상단 HUD 3칸을 금속 테두리 명패로 (지금은 도형) |

다른 음식으로 바꾸려면 `lib/games/games/oven_door_logic.dart`의 `OvenFoods`에 항목을 추가하고, 그 `id`로 `food_<id>.png`, `food_<id>_raw.png`, `food_<id>_burnt.png`를 넣는다.

## 3. AI 프롬프트

**공통 스타일** (모든 프롬프트 끝에):
```
warm cozy rustic bakery, painterly game illustration, soft golden-orange lighting,
rich but clean textures, clear readable silhouettes, no text, no watermark
```

**물체(투명 배경 필요)** 는 AI에게 **투명 PNG로 바로** 받는다. 끝에 아래를 붙인다:
```
isolated object, transparent background (PNG with alpha channel), no shadow on the background
```
투명 PNG를 못 주는 도구라면 대신 아래를 붙여 초록 배경으로 받고 배경을 지운다(`docs/sprite_creation_guide.md`):
```
isolated on a solid pure green background (#00FF00), even lighting, no shadows on background
```

| 에셋 | 프롬프트 |
|---|---|
| bg_bakery | `first-person view inside a cozy rustic bakery at dusk, wooden ceiling beams, brick walls, two warm pendant lamps, arched windows on both sides with evening light, shelves with jars and small plants, the center of the image is a plain dark wall area reserved for a large oven, slightly blurred background, wide landscape image, aspect ratio 16:9, exactly 1600x900 pixels` |
| oven_body | `front view of a large heavy cast-iron bakery oven, weathered dark grey-brown metal with rivets, a thick horizontal bar on top, a round dial on the lower right, a large rectangular oven opening that is completely empty and fully transparent, the opening spans from 12.5% to 87.5% of the width and from 22% to 90% of the height, straight-on orthographic view, the oven fills the whole canvas edge to edge, aspect ratio 88:69 (about 9:7, slightly wider than tall), exactly 880x690 pixels` (표시등은 코드가 그리므로 넣지 않음) |
| oven_inside | `looking straight into a very deep industrial bakery tunnel oven, one-point perspective with the vanishing point at the horizontal center and 51% down from the top, metal racks and rails on both side walls receding into the distance, rows of glowing heat lamps on the ceiling getting smaller with depth, bright orange glow and a round fan grille at the far back wall, warm haze, symmetrical, fills the whole canvas, aspect ratio 66:47 (about 7:5), exactly 660x470 pixels` |
| oven_door | `front view of a flat heavy cast-iron sliding oven door panel with no hinges, a large rectangular window cut-out that is completely empty and fully transparent (no glass, see-through hole), the window spans from 14% to 86% of the width and from 14% to 78% of the height, a sturdy vertical metal grab handle on the right edge at 93% of the width running from 52% to 88% of the height, the lower center left plain, riveted edges, weathered texture, straight-on orthographic view, the panel fills the whole canvas edge to edge, aspect ratio 684:494 (about 18:13), exactly 684x494 pixels` |
| glove | `a right hand wearing a thick dark grey quilted oven mitt with a brown leather cuff, seen from the back of the hand, fingers wrapped around an invisible vertical bar, gripping firmly, cut off at the wrist, centered, square image, aspect ratio 1:1, exactly 512x512 pixels` |
| food_baguette | `a long golden-brown crusty baguette with diagonal score marks, lightly dusted with flour, side view lying perfectly horizontal, fills the frame from left to right, very wide image, aspect ratio 4:1, exactly 1024x256 pixels` |
| food_baguette_raw | `the same baguette shape as unbaked pale dough with diagonal score marks, soft matte surface, side view lying perfectly horizontal, fills the frame from left to right, very wide image, aspect ratio 4:1, exactly 1024x256 pixels` |
| food_baguette_burnt | `the same baguette shape but burnt black, charred crust with a few cracks, thin smoke, side view lying perfectly horizontal, fills the frame from left to right, very wide image, aspect ratio 4:1, exactly 1024x256 pixels` |
| tray | `top-down view of a rectangular dark steel baking sheet tray with a slightly raised rim, a few scratches and baked-on spots, long side horizontal, fills the frame edge to edge, wide image, aspect ratio 8:3, exactly 1024x384 pixels` |
| 아이콘 3종 | `simple flat game HUD icon of [an open palm / a stopwatch / a baguette], white fill, thick dark outline, centered, no background detail, square image, aspect ratio 1:1, exactly 128x128 pixels` |

**크기 맞추기**: AI 도구 대부분은 정해진 비율(1:1, 16:9 등)로만 그린다. 위 비율에 가장 가까운 것으로 받은 뒤 **위 크기로 정확히 잘라 줄인다**(가장자리를 잘라 비율을 맞추고, 그다음 크기를 줄임 — 늘이면 찌그러진다). 오븐 몸체와 문은 투명한 입구·창 위치(%)가 코드와 맞아야 하므로, 자른 뒤 위치가 맞는지 확인한다.

## 4. 만드는 순서와 요령

1. **배경을 먼저** 만들고, 이후 모든 그림은 그 배경을 **스타일 참고 이미지**로 넣어 생성한다(Midjourney `--sref`, ChatGPT·Gemini에 이미지 첨부). 색감과 조명을 맞추는 가장 확실한 방법.
2. **오븐 속은 터널 원근**이 핵심이다. 소실점이 가운데에서 크게 벗어나면 바게트가 나오는 선과 어긋난다.
3. 문·오븐 몸체는 **정면(orthographic)** 으로 받는다. 비스듬하면 코드의 원근 변형과 어긋난다.
4. 바게트 3종(반죽·빵·탄 것)은 **하나를 만든 뒤 "same baguette but …"으로 변형**해 길이·굵기를 맞춘다. 다르면 굽는 동안 겹쳐 바뀔 때 튄다.
5. 투명 PNG로 받으면 **배경뿐 아니라 문 유리창 자리와 오븐 입구도 투명**한지 확인한다(유리는 코드가 그림). 그 안이 채워져 나오면 다시 생성하거나 그 부분만 지운다. 그 밖의 반투명한 곳(가장자리 번짐 등)은 불투명하게 정리한다.
6. 파일을 넣고 `flutter run -t lib/dev_preview.dart`로 확인한다.
